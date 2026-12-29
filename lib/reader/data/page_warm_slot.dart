import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:kartka/browse/manga_detail_slot.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/background_paced.dart';
import 'package:kartka/core/source/chapter_warmer.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/core/source/shown_page_gate.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';

/// Fetches the Continue chapter's page list ahead (the progress chapter,
/// else the first unread one) once the manga's details screen has loaded,
/// so tapping Continue opens from [cache] (971debc8).
///
/// Only after [loaded]: beside the details screen's own fetch (the same
/// rate-limited source) it would slow that. Untimed and unreported: no one
/// waits on it, and a WebView timeout only marks the source.
///
/// Also the app's [ChapterWarmer]: the Updates sheet warms the chapter a
/// tap there most likely opens, the same way, from its first page.
class PageWarmSlot implements RowsSeenSlot, ChapterWarmer, ShownPageGate {
  /// Warms through [cache]; the repositories are read late (registry).
  new({
    required this.cache,
    required this.findSource,
    required this.progress,
    required this.downloads,
    required this.images,
    this.standIns = _none,
    this.quiet,
    this.cancelPause = const Duration(seconds: 3),
    this.maxHold = const Duration(seconds: 40),
    DateTime Function() now = DateTime.now,
  }) : _now = now;

  /// Where the page list goes.
  final PageListCache cache;

  /// The source with this id, or null.
  final Future<MangaSource?> Function(String sourceId) findSource;

  /// Reading progress, which names the Continue chapter.
  final ProgressRepository? Function() progress;

  /// Downloaded chapters, which need no warm-up.
  final DownloadRepository? Function() downloads;

  /// Where the chapter's first page images go (28fffd0a).
  final PageImageWarmer images;

  /// Brings a chapter from another source when its own blocks this device.
  final StandInPages? Function() standIns;

  /// Holds the images after page 1, and chapters no one picked, while the
  /// user taps around.
  final UserQuiet? Function()? quiet;

  /// How long the row prefetch waits after the host cancelled it for a
  /// shown page, before it goes on with the same row.
  final Duration cancelPause;

  /// Longest a row prefetch holds downloads back ([idle]).
  final Duration maxHold;

  final DateTime Function() _now;
  Future<void> _likely = Future.value();
  Completer<void>? _rowsDone;
  DateTime _rowsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Downloads wait for the row prefetch (at most [maxHold] after it began):
  /// they share the source's one background permit a second, and a prefetch
  /// queued behind three downloads reached row 9 of 20 in 40 s, so the
  /// rows tapped after it were opened with their page lists uncached.
  @override
  Future<void> idle() {
    final done = _rowsDone;
    if (done == null) return Future.value();
    final left = maxHold - _now().difference(_rowsAt);
    if (left <= Duration.zero) return Future.value();
    return done.future.timeout(left, onTimeout: () {});
  }

  /// The latest run for the rows on screen, and its number: a newer stop of
  /// the list, or another manga, ends the one before.
  Future<void> _seen = Future.value();
  var _seenRun = 0;

  /// Page 1 of the first [maxRows] rows, one at a time.
  Future<void> _firsts = Future.value();

  @override
  void opened(MangaKey key) => _seenRun++;

  /// The rows the user scrolled to go before the first [maxRows]: row 33
  /// waited 1.6 s on the phone, as nothing was fetched past row 20
  /// (0e89adae).
  @override
  void rowsSeen(MangaKey key, List<String> unreadRows) {
    final run = ++_seenRun;
    _seen = _warmSeen(key, unreadRows, () => run != _seenRun);
  }

  /// Most chapter rows whose page list and page 1 one visit fetches ahead: a
  /// MangaPill image its CDN does not hold takes 1.2-1.5 s, and a row tapped
  /// without its page 1 showed all of it (0e89adae, 28fffd0a). A source
  /// admitting 2 requests a second spends ~20 s of paced background
  /// requests on them. Rows beyond it wait until they are on screen
  /// ([rowsSeen]); a tap before that fetches the page list and page 1 in a
  /// row, which takes 1.3-1.6 s (64f0bd6f, 0e89adae).
  static const maxRows = 20;

  /// Times one visit's prefetch goes on after a shown page cancelled it.
  static const maxCancels = 6;

  @override
  void loaded(
    MangaKey key, {
    String? firstUnread,
    List<String> unreadRows = const [],
  }) => unawaited(
    _warm(key, firstUnread).then((_) => _warmRows(key, unreadRows)),
  );

  /// The page lists and page 1 of the first [maxRows] of [rows]. The images
  /// run beside the lists: a row whose image is not there yet has its list
  /// at least.
  Future<void> _warmRows(MangaKey key, List<String> rows) async {
    if (rows.isEmpty) return;
    final done = Completer<void>();
    try {
      final source = await _paced(key);
      if (source == null) return;
      _rowsDone = done;
      _rowsAt = _now();
      await _eachRow(key, source, rows, before: _afterSeen, (first) {
        final image = _firsts.then((_) async {
          await _afterSeen();
          await _warmFirst(first);
        });
        return _firsts = image.then((_) {}, onError: (Object _) {});
      });
    } on Object {
      // Background work: the reader asks again when it opens.
    } finally {
      if (identical(_rowsDone, done)) _rowsDone = null;
      done.complete();
    }
  }

  /// The same for the rows on screen, until [stale].
  Future<void> _warmSeen(
    MangaKey key,
    List<String> rows,
    bool Function() stale,
  ) async {
    try {
      final source = await _paced(key);
      if (source == null) return;
      // One at a time here, so a stale run leaves none queued in the warmer.
      var images = Future<void>.value();
      await _eachRow(
        key,
        source,
        rows,
        stale: stale,
        (first) => images = images.then((_) => _warmFirst(first, stale: stale)),
      );
    } on Object {
      // Background work: the reader asks again when it opens.
    }
  }

  /// Waits until no run for the rows on screen is left.
  Future<void> _afterSeen() async {
    for (Future<void>? run; !identical(run, _seen);) {
      run = _seen;
      await run;
    }
  }

  /// The source of [key], if its rows may be fetched ahead: only one that
  /// declares a limiter ([BackgroundPaced]).
  Future<MangaSource?> _paced(MangaKey key) async {
    final source = await findSource(splitMangaKey(key).$1);
    if (source == null || source is! BackgroundPaced) return null;
    // It would refuse every row; a tapped one asks its stand-in.
    if (standIns()?.blocked(source.ref.id) ?? false) return null;
    return source;
  }

  /// Fetches the page lists of the undownloaded [rows], [maxRows] at most,
  /// as background work (the host paces it, a shown page cancels it), and
  /// hands each row's page 1 to [image], so tapping a row opens with nothing
  /// to fetch. Ends once every image has.
  Future<void> _eachRow(
    MangaKey key,
    MangaSource source,
    List<String> rows,
    Future<void> Function(List<PageRef> first) image, {
    Future<void> Function()? before,
    bool Function() stale = _never,
  }) async {
    final mangaUrl = splitMangaKey(key).$2;
    var cancels = 0;
    var fetched = 0;
    final images = <Future<void>>[];
    // Downloaded rows cost nothing: they do not count against the cap.
    for (final url in rows.take(maxRows * 3)) {
      if (fetched >= maxRows) break;
      final offline = await downloads()?.offlinePages(key, url);
      if (offline != null && offline.isNotEmpty) continue;
      await before?.call();
      // A shown page cancels background work: wait for it, go on.
      final address = pageAddress(source, mangaUrl, url);
      while (!stale() && !await cache.prefetch(source, address)) {
        if (++cancels > maxCancels) return;
        await Future<void>.delayed(cancelPause);
      }
      if (stale()) return;
      fetched++;
      final first = cache.kept(source, address)?.take(1).toList();
      if (first == null) continue; // Failed, or Continue's own warm-up.
      images.add(image(first));
    }
    await Future.wait(images);
  }

  /// A row's page 1 ([first]) as background work, one row at a time (the
  /// warmer's own chain), until [stale]; goes on after a shown page
  /// cancelled it.
  Future<void> _warmFirst(
    List<PageRef> first, {
    bool Function() stale = _never,
  }) async {
    var cancels = 0;
    while (!stale() && !await runAsBackground(() => images.warm(first))) {
      if (++cancels > maxCancels) return;
      await Future<void>.delayed(cancelPause);
    }
  }

  Future<void> _warm(MangaKey key, String? firstUnread) async {
    try {
      final saved = await progress()
          ?.watch(key)
          .first
          .timeout(const Duration(seconds: 2));
      final url = saved?.chapterUrl ?? firstUnread;
      if (url == null) return;
      await _warmChapter(key, url, saved?.chapterUrl == url ? saved!.page : 0);
    } on Object {
      // Background work: the reader asks again when it opens.
    }
  }

  @override
  void warmChapter(MangaKey key, String chapterUrl) =>
      unawaited(_warmChapter(key, chapterUrl, 0).catchError((Object _) {}));

  @override
  void warmLikely(List<LikelyChapter> chapters) {
    final since = quiet?.call()?.now();
    _likely = _likely.then((_) async {
      for (final (:key, :chapterUrl) in chapters) {
        await quiet?.call()?.turn(splitMangaKey(key).$1, since: since);
        try {
          await runAsAhead(() => _pages(key, chapterUrl), cancellable: false);
        } on Object {
          // Background work: the reader asks again when it opens.
        }
      }
    });
  }

  /// The page list and page [from] of [url] at once, then the images after
  /// it once the user is quiet: a tap on another chapter needs both of the
  /// requests a second MangaFire serves (d4a6f1c5).
  Future<void> _warmChapter(MangaKey key, String url, int from) async {
    final pages = await _pages(key, url);
    if (pages == null) return;
    final at = from < pages.length ? from : 0;
    await images.warm(pages, from: at, only: 1);
    // Not awaited: the rows' page lists do not wait for quiet.
    unawaited(_warmRest(pages, at + 1));
  }

  Future<void> _warmRest(List<PageRef> pages, int from) async {
    await quiet?.call()?.idle();
    await runAsAhead(
      () => images.warm(pages, from: from, only: images.count - 1),
      cancellable: false,
    );
  }

  /// The page list of [url]; null when there is nothing to fetch
  /// (downloaded, or no source).
  Future<List<PageRef>?> _pages(MangaKey key, String url) async {
    final offline = await downloads()?.offlinePages(key, url);
    if (offline != null && offline.isNotEmpty) return null;
    final (sourceId, mangaUrl) = splitMangaKey(key);
    final source = await findSource(sourceId);
    if (source == null) return null;
    return await (standIns()?.pages(key, source, url, cache.pages) ??
        cache.pages(source, pageAddress(source, mangaUrl, url)));
  }

  @override
  Widget build(BuildContext context, MangaKey key, MangaDetails details) =>
      const SizedBox.shrink();

  static StandInPages? _none() => null;

  static bool _never() => false;
}
