import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/state/chapter_order.dart';
import 'package:kartka/browse/state/detail_prefetch.dart';
import 'package:kartka/browse/state/detail_store.dart';
import 'package:kartka/browse/state/read_state.dart';
import 'package:kartka/browse/state/refresh_outcome.dart';
import 'package:kartka/browse/state/source_wait.dart';
import 'package:kartka/browse/state/stored_detail.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/stored_chapters.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/platform/extension_runtime.dart';

export 'package:kartka/browse/state/source_wait.dart' show SourceUnavailable;

part 'manga_detail_seed.dart';

/// State and actions of the manga detail screen.
class MangaDetailController extends ChangeNotifier {
  /// Creates a controller for the manga at [mangaUrl] in [sourceId].
  new(
    this._deps, {
    required this.sourceId,
    required this.mangaUrl,
    this.sourceWait = const Duration(seconds: 10),
  }) : key = mangaKeyOf(sourceId, mangaUrl);

  final BrowseDeps _deps;

  /// Source id from the route.
  final String sourceId;

  /// Manga url from the route.
  final String mangaUrl;

  /// The manga's key.
  final MangaKey key;

  /// How long to wait for a runtime source (Suwayomi, plugin) to appear.
  final Duration sourceWait;

  /// Loaded details; null while loading or after a failure.
  MangaDetails? details;

  /// Chapters oldest-first.
  List<ChapterInfo> chapters = const [];

  /// Failure of the last [load].
  Object? error;

  /// Whether a [load] is in flight.
  bool loading = false;

  /// Whether fresh [details] show while the chapter list still loads.
  bool listPending = false;
  bool _disposed = false;
  StackTrace? _stack;
  StreamSubscription<void>? _listed; // a missing source turning up

  /// Loads details and a fresh chapter list in parallel; after a
  /// [SourceUnavailable] (Retry) every provider re-lists its sources first.
  /// A failure is logged as `details.load` (source id only, URLs stripped),
  /// except a missing source (`isMissingSource`): the screen says so.
  /// Stale-while-revalidate: with nothing shown yet, a library entry (and
  /// its stored chapters) shows at once; a failed refresh keeps it.
  Future<void> load() async {
    await _load();
    final failure = error;
    if (failure != null) await _log('details.load', failure, _stack);
  }

  Future<void> _log(String kind, Object failure, [StackTrace? stack]) =>
      logDetailFailure(_deps, sourceId, kind, failure, stack);

  Future<void> _load() async {
    if (error is SourceUnavailable) unawaited(_deps.sources.refresh());
    loading = true;
    error = null;
    _notify();
    // Started before the seed: the seed must never delay the network.
    final ahead = _deps.prefetch.take(key);
    final fresh = _fetch(ahead)..ignore();
    if (details == null) await _seed(ahead?.tile);
    try {
      final (d, list) = await fresh;
      final shownCover = listPending ? null : details?.coverUrl;
      details = shownCover == null ? d : withCover(d, shownCover);
      keepStoredDetail(_deps, key, d).ignore(); // Only a cache.
      chapters = readingOrder(list);
    } on Object catch (e, stack) {
      // Early details (and a list that beat them) go again: the failure
      // screen and Retry show as before.
      if (listPending) {
        details = null;
        chapters = const [];
      }
      error = e;
      _stack = stack;
      if (e is SourceUnavailable) {
        _listed ??= whenListed(_deps.sources, sourceId, _relisted);
      }
    }
    loading = false;
    listPending = false;
    _notify();
  }

  /// With nothing shown, or only the tile, details show as they come
  /// ([listPending]): on MangaFire 0.09 s, beside a 1-2.9 s chapter list
  /// (9f7cad2f). A hovered or pressed tile's fetches ([ahead]) are reused.
  Future<(MangaDetails, List<ChapterInfo>)> _fetch(
    PrefetchedDetail? ahead,
  ) async {
    final Future<MangaDetails> pending;
    final Future<List<ChapterInfo>> list;
    Future<List<ChapterInfo>>? held; // What the source holds already.
    if (ahead != null) {
      (pending, list) = (ahead.details, ahead.chapters);
      held = ahead.stored;
      if (held != null) unawaited(held.then(_early));
    } else {
      final source = await waitForSource(_deps.sources, sourceId, sourceWait);
      // A list the screen already shows is refreshed behind a tapped row's
      // calls: its paged requests (five on MangaFire) fill the source's
      // limiter for seconds, and a row tapped meanwhile waited behind them
      // (4737fcec). Never cancelled: leaving the reader sends cancelAhead
      // just as this screen opens, and it failed `details.load: cancelled`
      // (708f9d51).
      final shown = await _deps.chapters.stored(key) != null;
      T pace<T>(T Function() body) =>
          shown ? runAsAhead(body, cancellable: false) : body();
      list = pace(() => _deps.chapters.load(key, refresh: true))..ignore();
      // A list the reader waits on goes before the grid's queued covers on
      // the source's rate limiter; a background refresh does not.
      if (!shown) _deps.coversYieldTo?.call(list);
      pending = pace(() => source.details(mangaUrl));
      // A source that holds chapters already (a Suwayomi server's database)
      // lists them at once: the reader taps one while the full refresh runs.
      // The refresh took 4-15 s on MangaFire; its list replaces this one.
      if (!shown && source is StoredChapters) {
        held = (source as StoredChapters)
            .storedChapters(mangaUrl)
            .catchError((Object _) => const <ChapterInfo>[]);
        unawaited(held.then(_early));
      }
    }
    unawaited(list.then(_early, onError: (Object _) {}));
    final d = await pending;
    if (details == null || listPending) {
      details = d;
      listPending = true;
      _notify();
    }
    // Held rows that landed before the details had nothing to show on.
    if (held != null) unawaited(held.then(_early));
    return (d, await list);
  }

  /// A source listed after it failed as missing loads by itself.
  void _relisted() {
    _listed = null;
    if (!_disposed && !loading && error is SourceUnavailable) unawaited(load());
  }

  /// Re-fetches the chapter list through `BrowseDeps.updates` (diffed
  /// against the stored list and persisted); details stay. With no fresh
  /// details shown it reloads instead, reporting the chapters not shown
  /// before. Any failure is logged once, as `details.refresh` (never also
  /// `details.load`), with the source id only and URLs stripped.
  Future<RefreshOutcome> refresh() async {
    if (details == null || error != null) return await _reload();
    switch (await _deps.updates.check(key)) {
      case UpdateFound(:final chapters, :final added):
        this.chapters = readingOrder(chapters);
        _notify();
        return RefreshSucceeded(added);
      case UpdateFailed(:final error, :final stack):
        return await _failed(error, stack);
    }
  }

  Future<RefreshOutcome> _reload() async {
    final shown = {for (final c in chapters) c.url};
    await _load();
    final failure = error;
    if (failure != null) return await _failed(failure, _stack);
    return RefreshSucceeded([
      if (shown.isNotEmpty)
        for (final c in chapters)
          if (!shown.contains(c.url)) c,
    ]);
  }

  Future<RefreshOutcome> _failed(Object failure, StackTrace? stack) async {
    await _log('details.refresh', failure, stack);
    return RefreshFailed(failure);
  }

  /// Whether the manga is in the library, live.
  Stream<bool> inLibrary() => _deps.library
      .watch()
      .map((entries) => entries.any((e) => e.key == key))
      .distinct();

  /// Read marks + progress, live; feed to `readUrls` with [chapters].
  Stream<ReadMarks> readMarks() => watchReadMarks(_deps.progress, key);

  /// Reading progress, live (drives "Continue").
  Stream<ReadingProgress?> progress() => _deps.progress.watch(key);

  /// Adds the manga to (or removes it from) the library.
  Future<void> setInLibrary({required bool add}) async {
    final d = details;
    if (!add) {
      await _deps.library.remove(key);
      await _deps.details.remove(key);
      return;
    }
    if (d == null) return;
    await _deps.details.write(key, d);
    final now = _deps.clock();
    await _deps.library.upsert(
      LibraryEntry(
        key: key,
        sourceId: sourceId,
        mangaUrl: mangaUrl,
        title: d.title,
        coverUrl: d.coverUrl,
        addedAt: now,
        updatedAt: now,
      ),
    );
  }

  /// Marks [chapter] read or unread.
  Future<void> setRead(ChapterInfo chapter, {required bool read}) => read
      ? _deps.progress.markRead(key, chapter.url)
      : _deps.progress.markUnread(key, chapter.url);

  /// Queues [toDownload] (no-op without a downloads part).
  Future<void> download(Iterable<ChapterInfo> toDownload) async {
    final downloads = _deps.downloads;
    if (downloads == null) return;
    for (final c in toDownload) {
      await downloads.enqueue(key, c);
    }
  }

  /// Live download state of [chapterUrl]; null without a downloads part.
  Stream<DownloadState>? downloadState(String chapterUrl) =>
      _deps.downloads?.watch(key, chapterUrl);

  /// Whether queued chapters can be cancelled and downloaded ones deleted.
  bool get canManageDownloads => _deps.downloadService != null;

  /// Drops [chapter] from the download queue (no-op without the service).
  Future<void> cancelDownload(ChapterInfo chapter) async =>
      await _deps.downloadService?.cancel(key, chapter.url);

  /// Deletes [chapter]'s offline pages (no-op without the service).
  Future<void> deleteDownload(ChapterInfo chapter) async =>
      await _deps.downloadService?.deleteChapter(key, chapter.url);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_listed?.cancel());
    super.dispose();
  }
}
