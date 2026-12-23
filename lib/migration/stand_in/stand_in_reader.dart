import 'dart:async';
import 'dart:convert';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stale_chapter_error.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';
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

  /// What a metadata service knows of the series with this title.
  final Future<MangaFacts?> Function(String title) known;

  /// Longest search for a stand-in; past it the block itself is the answer.
  final Duration limit;

  final KeyValueStore _kv;
  final StandInFinder _finder;
  final DateTime Function() _now;
  final _blocks = <String, ({Object error, DateTime at})>{};
  final _lists = <MangaKey, ({StandIn found, DateTime at})>{};

  @override
  bool blocked(String sourceId) => _block(sourceId) != null;

  Object? _block(String sourceId) => switch (_blocks[sourceId]) {
    final b? when _now().difference(b.at) < rest => b.error,
    _ => null,
  };

  void _heard(MangaSource source, Object error) {
    if (isBlockedError(error)) {
      _blocks[source.ref.id] = (error: error, at: _now());
    }
  }

  @override
  Future<List<PageRef>> pages(
    MangaKey key,
    MangaSource own,
    String chapterUrl,
    PageFetch fetch, {
    bool fresh = false,
    void Function()? onStandIn,
  }) async {
    var block = fresh ? null : _block(own.ref.id);
    var stack = StackTrace.current;
    if (block == null) {
      try {
        final pages = await fetch(own, chapterUrl);
        _blocks.remove(own.ref.id);
        return pages;
      } on Object catch (e, s) {
        final met = e is StaleChapterError ? await _listBlock(key, own) : e;
        if (met == null || !isBlockedError(met)) rethrow;
        _heard(own, met);
        (block, stack) = (met, s);
      }
    }
    onStandIn?.call();
    List<PageRef>? pages;
    try {
      pages = await _elsewhere(
        key,
        own.ref.id,
        chapterUrl,
        fetch,
      ).timeout(limit, onTimeout: () => null);
    } on ExtensionCallCancelled {
      rethrow;
    } on Object {
      // The search failed (a store, a lookup): the block is the answer.
    }
    return pages ?? Error.throwWithStackTrace(block, stack);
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
  /// none has.
  Future<List<PageRef>?> _elsewhere(
    MangaKey key,
    String ownId,
    String chapterUrl,
    PageFetch fetch,
  ) async {
    final (listed, facts) = await (targets(ownId), stored(key)).wait;
    final left = [
      for (final s in listed)
        if (!blocked(s.ref.id)) s,
    ];
    final own = facts?.chapters ?? const <ChapterInfo>[];
    final kept = await _remembered(key, left);
    if (kept != null) {
      final pages = await _pagesOf(kept, chapterUrl, own, fetch);
      if (pages != null) return pages;
      _lists.remove(key);
    }
    final entry = await entryOf(key) ?? entryOfDetails(key, facts?.details);
    if (entry == null) return null;
    final names = await known(entry.title);
    while (left.isNotEmpty) {
      final found = await _finder.find(
        entry,
        chapterUrl,
        left,
        stored: facts,
        known: names,
        onError: _heard,
      );
      if (found == null) return null;
      final pages = await _pagesOf(found, chapterUrl, own, fetch);
      if (pages != null) {
        _lists[key] = (found: found, at: _now());
        await _kv.set(
          '$prefix$key',
          jsonEncode({'source': found.source.ref.id, 'url': found.mangaUrl}),
        );
        return pages;
      }
      left.removeWhere((s) => s.ref.id == found.source.ref.id);
    }
    return null;
  }

  /// The stand-in found for [key] before, if its source is among [sources]
  /// and still lists it.
  Future<StandIn?> _remembered(MangaKey key, List<MangaSource> sources) async {
    if (_lists[key] case final l? when _now().difference(l.at) < listKeep) {
      if (!blocked(l.found.source.ref.id)) return l.found;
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

  /// The pages of [chapterUrl] (in the [own] list) on [found]; null when it
  /// has none or fails.
  Future<List<PageRef>?> _pagesOf(
    StandIn found,
    String chapterUrl,
    List<ChapterInfo> own,
    PageFetch fetch,
  ) async {
    final urls = sameChapter(chapterUrl, own, found.chapters);
    for (final url in urls.take(maxUploads)) {
      final pages = await _orNull(
        found.source,
        () => fetch(found.source, url).timeout(_finder.timeout),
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
