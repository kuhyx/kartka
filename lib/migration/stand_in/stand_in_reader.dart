import 'dart:async';
import 'dart:convert';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/core/source/stale_chapter_error.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/migration/stand_in/near_chapter.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';

/// The app's [StandInPages]: remembers which sources block this device and
/// which manga elsewhere stands in for each entry.
class StandInReader implements StandInPages {
  /// Reads the library and the sources through the given lookups, as the
  /// registry they come from is late.
  new({
    required this.targets,
    required this.entryOf,
    required this.stored,
    required this.known,
    required this.numberOf,
    required this._kv,
    StandInFinder? finder,
    this.limit = const Duration(seconds: 25),
    this._now = DateTime.now,
  }) : _finder = finder ?? StandInFinder();

  /// Key prefix of the found stand-ins: `<prefix><mangaKey>` = JSON
  /// `{source, url}`. Kept until it no longer has a wanted chapter.
  static const prefix = 'reader.standIn.';

  /// How long a source that blocked this device is not asked again: every
  /// open would wait for the refusal first.
  static const rest = Duration(minutes: 30);

  /// How long a stand-in's chapter list is used again, so reading on does
  /// not fetch it for every chapter.
  static const listKeep = Duration(minutes: 10);

  /// Uploads of one chapter tried on a stand-in (a group's may be a link to
  /// another site, with no pages).
  static const maxUploads = 3;

  /// The sources to look on for a manga of the source with this id, best
  /// first.
  final Future<List<MangaSource>> Function(String ownId) targets;

  /// The library entry with this key; null when the manga is not in it.
  final Future<LibraryEntry?> Function(MangaKey key) entryOf;

  /// What this device stored of a manga.
  final Future<DupeFacts?> Function(MangaKey key) stored;

  /// What a metadata service knows of this series.
  final Future<MangaFacts?> Function(LibraryEntry entry) known;

  /// The number of a chapter the reading position is in; null for others.
  final Future<double?> Function(MangaKey key, String chapterUrl) numberOf;

  /// Longest search for a stand-in; past it the block itself is the answer.
  final Duration limit;

  final KeyValueStore _kv;
  final StandInFinder _finder;
  final DateTime Function() _now;
  final _blocks = <String, ({Object error, DateTime at})>{};
  final _lists = <MangaKey, ({StandIn found, DateTime at})>{};
  final _misses = <MangaKey, List<String>>{};
  // By manga, not for the whole source: one site can have several image
  // hosts, and MangaDot's others served (bcf6a474).
  final _imageless = <(MangaKey, String), ({Object error, DateTime at})>{};

  @override
  String? whyNone(MangaKey key) => _misses[key]?.join('\n');

  @override
  bool blocked(String sourceId) => _block(sourceId) != null;

  Object? _block(String sourceId) => _resting(_blocks[sourceId]);

  Object? _noImages(MangaKey key, String sourceId) =>
      _resting(_imageless[(key, sourceId)]);

  Object? _resting(({Object error, DateTime at})? refused) =>
      refused != null && _now().difference(refused.at) < rest
      ? refused.error
      : null;

  @override
  String? imageFailed(MangaKey key, PageRef page, Object error) {
    final id = extImageSource(page.imageUrl);
    if (id == null || !isBlockedError(error)) return null;
    _imageless[(key, id)] = (error: error, at: _now());
    return id;
  }

  void _heard(MangaSource source, Object error) {
    if (isBlockedError(error)) {
      _blocks[source.ref.id] = (error: error, at: _now());
    }
  }

  @override
  Future<List<PageRef>> pages(
    MangaKey key,
    MangaSource? own,
    String chapterUrl,
    PageFetch fetch, {
    bool fresh = false,
    void Function()? onStandIn,
    void Function(String note)? onNear,
  }) async {
    final (ownId, mangaUrl) = splitMangaKey(key);
    // Why the own source gives no pages: thrown when nothing else does.
    var refusal = own == null
        ? UnknownSourceError(ownId)
        : (fresh ? null : _block(ownId));
    final noImages = own != null && !fresh && refusal == null
        ? _noImages(key, ownId)
        : null;
    refusal ??= noImages;
    var stack = StackTrace.current;
    if (own != null && refusal == null) {
      try {
        final pages = await fetch(own, pageAddress(own, mangaUrl, chapterUrl));
        _blocks.remove(ownId);
        _misses.remove(key);
        return pages;
      } on Object catch (e, s) {
        final met = e is StaleChapterError ? await _listBlock(key, own) : e;
        if (met == null ||
            !(isBlockedError(met) || isMissingChapterError(met))) {
          rethrow;
        }
        _heard(own, met);
        (refusal, stack) = (met, s);
      }
    }
    onStandIn?.call();
    final misses = _misses[key] = [];
    final near = NearChapters();
    List<PageRef>? pages;
    try {
      pages = await _elsewhere(key, ownId, chapterUrl, fetch, misses.add, near)
          .timeout(
            limit,
            onTimeout: () {
              misses.add('no answer in ${limit.inSeconds} s');
              return null;
            },
          );
    } on ExtensionCallCancelled {
      rethrow;
    } on Object catch (e) {
      // The search failed (a store, a lookup): the refusal is the answer.
      misses.add('$e');
    }
    if (onNear != null && pages == null) {
      for (final n in near.best(maxUploads)) {
        pages = await _pagesOf(n.found, n.urls, fetch);
        if (pages == null) continue;
        onNear(n.note);
        break;
      }
    }
    if (pages != null) _misses.remove(key);
    if (pages == null && noImages != null) {
      // Each page then says why it fails, with a Retry of its own.
      return await fetch(own!, pageAddress(own, mangaUrl, chapterUrl));
    }
    return pages ?? Error.throwWithStackTrace(refusal!, stack);
  }

  /// What [own]'s chapter list of [key] fails with; null when it loads. An
  /// extension refuses a chapter URL of its older version without asking the
  /// site, and the list the new URL is read from may be blocked.
  Future<Object?> _listBlock(MangaKey key, MangaSource own) async {
    try {
      await own.chapters(splitMangaKey(key).$2).timeout(_finder.timeout);
      return null;
    } on Object catch (e) {
      return e;
    }
  }

  /// The chapter's pages on the first source that has them: the remembered
  /// stand-in, else the ones the finder brings, one after another. Null when
  /// none has; [near] then holds those with a part near it.
  Future<List<PageRef>?> _elsewhere(
    MangaKey key,
    String ownId,
    String chapterUrl,
    PageFetch fetch,
    void Function(String why) onMiss,
    NearChapters near,
  ) async {
    final (listed, facts, number) = await (
      targets(ownId),
      stored(key),
      numberOf(key, chapterUrl),
    ).wait;
    for (final s in listed) {
      if (_block(s.ref.id) ?? _noImages(key, s.ref.id) case final e?) {
        onMiss('${s.ref.name}: $e');
      }
    }
    final left = [
      for (final s in listed)
        if (!blocked(s.ref.id) && _noImages(key, s.ref.id) == null) s,
    ];
    final own = facts?.chapters ?? const <ChapterInfo>[];
    List<String> urlsIn(StandIn s) =>
        sameChapter(chapterUrl, own, s.chapters, number: number);
    final kept = await _remembered(key, left);
    if (kept != null) {
      final pages = await _pagesOf(kept, urlsIn(kept), fetch);
      if (pages != null) return pages;
      _lists.remove(key);
    }
    final entry = await entryOf(key) ?? entryOfDetails(key, facts?.details);
    if (entry == null) return null;
    final names = await known(entry);
    final wanted = chapterNumber(chapterUrl, own, number);
    while (left.isNotEmpty) {
      final found = await _finder.find(
        entry,
        chapterUrl,
        left,
        stored: facts,
        known: names,
        number: number,
        onError: _heard,
        onMiss: onMiss,
        onSure: (found) => near.add(found, wanted),
      );
      if (found == null) return null;
      final pages = await _pagesOf(found, urlsIn(found), fetch);
      if (pages != null) {
        _lists[key] = (found: found, at: _now());
        await _kv.set(
          '$prefix$key',
          jsonEncode({'source': found.source.ref.id, 'url': found.mangaUrl}),
        );
        return pages;
      }
      onMiss('${found.source.ref.name}: no pages');
      left.removeWhere((s) => s.ref.id == found.source.ref.id);
    }
    return null;
  }

  /// The stand-in found for [key] before, if its source is among [sources]
  /// and still lists it.
  Future<StandIn?> _remembered(MangaKey key, List<MangaSource> sources) async {
    if (_lists[key] case final l? when _now().difference(l.at) < listKeep) {
      if (sources.any((s) => s.ref.id == l.found.source.ref.id)) {
        return l.found;
      }
    }
    final raw = await _kv.get('$prefix$key');
    if (raw == null) return null;
    if (jsonDecode(raw) case {
      'source': final String id,
      'url': final String url,
    }) {
      final source = sources.where((s) => s.ref.id == id).firstOrNull;
      if (source == null) return null;
      final list = await _orNull(
        source,
        () => source.chapters(url).timeout(_finder.timeout),
      );
      if (list == null) return null;
      final found = (source: source, mangaUrl: url, chapters: list);
      _lists[key] = (found: found, at: _now());
      return found;
    }
    return null;
  }

  /// The pages of the first of [urls] on [found]; null when it has none or
  /// fails.
  Future<List<PageRef>?> _pagesOf(
    StandIn found,
    List<String> urls,
    PageFetch fetch,
  ) async {
    for (final url in urls.take(maxUploads)) {
      final pages = await _orNull(
        found.source,
        () => fetch(
          found.source,
          pageAddress(found.source, found.mangaUrl, url),
        ).timeout(_finder.timeout),
      );
      if (pages != null && pages.isNotEmpty) return pages;
    }
    return null;
  }

  /// [ask]'s answer, or null when it failed. A cancelled call (a download's,
  /// for the page on screen) is no failure: its caller asks again.
  Future<T?> _orNull<T>(MangaSource source, Future<T> Function() ask) async {
    try {
      return await ask();
    } on ExtensionCallCancelled {
      rethrow;
    } on Object catch (e) {
      _heard(source, e);
      return null;
    }
  }
}
