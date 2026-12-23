import 'dart:async';
import 'dart:typed_data';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/migration/auto/auto_lookup.dart' show lookupTitleScore;
import 'package:kartka/migration/same_manga.dart' show titleSimilarity;
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';

/// Loads the bytes of an image url.
typedef ImageLoad = Future<Uint8List> Function(String url);

/// The name in a manga's address: `/title/<id>-<name>` (MangaFire) or
/// `/manga/<id>/<name>` (AllManga).
final _urlName = RegExp('^/(?:title/[^/-]+-|manga/[^/]+/)([^/]+)\$');

/// The second of two equal letters at the end. MangaFire's addresses often
/// have one too many there (`lunch-zakee`, 152 of 522 in the library).
final _doubled = RegExp(r'(?<=([a-z]))\1$');

/// What a site put in a title that is no part of the name.
final _noise = RegExp(
  r'^\w+ flag icon | Project dj(?= - )| \((Doujinshi|\d+-page Manga)\)$',
  caseSensitive: false,
);

/// The Internet Archive's newest copy of the url that follows, unchanged.
const _archive = 'https://web.archive.org/web/2id_/';

/// How many words of a name are looked up when the whole finds nothing.
const _queryWords = 5;

final _serverThumbnail = RegExp(r'/api/v1/manga/\d+/thumbnail(\?|$)');

/// Loads a library cover, asking the entry's own source for a new url when
/// the stored one cannot load on this device.
///
/// `coverUrl` syncs, but its form belongs to the device that wrote it: the
/// desktop stores its Suwayomi server's thumbnail url, which wants a login
/// the phone does not have (612 of 713 covers blank, bcf6a474), and the
/// phone stores [kartkaExtScheme] urls, which the web build cannot load.
/// Covers also move or die on the site. The url found is kept in [kv] on
/// this device only, so the other device's own url stays as it is.
class CoverFinder {
  /// A finder loading through [load].
  new({
    required this.load,
    required this.kv,
    required this.entries,
    required this.source,
    required this.hasExtensions,
    required this.lookups,
    this.now = DateTime.now,
    this.timeout = const Duration(seconds: 30),
  });

  /// Fetches an image url.
  final ImageLoad load;

  /// Where found urls are kept, under [prefix].
  final KeyValueStore kv;

  /// The library as it is now.
  final Future<List<LibraryEntry>> Function() entries;

  /// The source with an id, waiting for it to be listed; throws when no
  /// provider has it.
  final Future<MangaSource> Function(String sourceId) source;

  /// Whether this device runs extensions itself (the phone).
  final bool hasExtensions;

  /// Know a series by any of its names, the first one asked first.
  final List<TitleLookup> Function() lookups;

  /// The clock [rest] is measured with.
  final DateTime Function() now;

  /// Longest wait for one answer. A search that never ended kept a tile
  /// blank for minutes, neither its cover nor its title (bcf6a474).
  final Duration timeout;

  /// How long a source that blocks this device is not asked again.
  static const rest = Duration(minutes: 30);

  final _resting = <String, (DateTime, Object)>{};

  /// Key prefix in [kv]; the manga key follows.
  static const prefix = 'library.cover.';

  /// Whether [url] can load on this device at all.
  bool usable(String url) => hasExtensions
      ? !_serverThumbnail.hasMatch(url)
      : !url.startsWith('$kartkaExtScheme:');

  /// Stored urls that cannot load on this device and have no url found yet
  /// (`CoverBackfill` fetches them before they are scrolled to).
  Future<List<String>> missing() async => [
    for (final e in await entries())
      if (e.coverUrl case final url? when !e.removed && !usable(url))
        if (await kv.get('$prefix${e.key}') == null) url,
  ];

  /// The cover stored as [url]: from [url] itself, else the url found
  /// before, else the one the source gives now, else the one of the same
  /// title in [lookups] or in another source of the library, else the
  /// archived one when its site is gone. Throws the first error when none
  /// loads.
  Future<Uint8List> get(String url) async {
    (Object, StackTrace)? first;
    Uint8List? page;
    if (usable(url)) {
      try {
        final bytes = await load(url);
        if (looksLikeImage(bytes)) return bytes;
        page = bytes; // A dead site's parking page, most likely.
      } on Object catch (e, s) {
        first = (e, s);
      }
    }
    try {
      return await _find(
        url,
        gone: first != null && isUnresolvedHostError(first.$1),
      );
    } on Object catch (e, s) {
      if (page != null) return page;
      final (error, stack) = first ?? (e, s);
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<Uint8List> _find(String url, {required bool gone}) async {
    final live = (await entries()).where((e) => !e.removed).toList();
    final entry = live.where((e) => e.coverUrl == url).firstOrNull;
    if (entry == null) throw StateError('no library entry has this cover');
    final key = '$prefix${entry.key}';
    (Object, StackTrace)? first;
    for (final (ask, own) in [
      (() => kv.get(key), false),
      (() => _ownCover(entry), true),
      for (final l in lookups()) (() => _lookedUp(entry, l), false),
      for (final id in {for (final e in live) e.sourceId})
        if (id != entry.sourceId) (() => _searched(entry, id), false),
      if (gone) (() async => '$_archive$url', false),
    ]) {
      try {
        final found = await ask();
        if (found == null || found == url) continue;
        final bytes = await load(found);
        if (!looksLikeImage(bytes)) continue;
        // Only the source's own: it may answer again after a namesake's.
        if (own) await kv.set(key, found);
        return bytes;
      } on Object catch (e, s) {
        first ??= (e, s); // The next one may still have it.
      }
    }
    final (error, stack) =
        first ??
        (StateError('${entry.sourceId} has no cover'), StackTrace.current);
    Error.throwWithStackTrace(error, stack);
  }

  Future<String?> _ownCover(LibraryEntry e) async =>
      (await _ask(e.sourceId, (s) => s.details(e.mangaUrl))).coverUrl;

  /// The cover of the series one of whose names is this title, for an
  /// entry whose site is dead, blocks this device or has no extension. A
  /// near match is not used, as it would show another manga's cover. The
  /// address of the manga can have a second name, which [names] may know.
  Future<String?> _lookedUp(LibraryEntry e, TitleLookup names) async {
    final inUrl = _urlName
        .firstMatch(e.mangaUrl)
        ?.group(1)
        ?.replaceAll('-', ' ');
    for (final name in {
      e.title,
      ?inUrl?.replaceFirst(_doubled, ''),
      ?inUrl,
    }.map(_clean)) {
      // A long name with one word spelled another way finds nothing at all.
      final words = name.split(' ');
      for (final query in {name, words.take(_queryWords).join(' ')}) {
        final series = await names.lookup(query).timeout(timeout);
        final cover = series
            .where(
              (s) =>
                  [s.title, ...s.altTitles].any((t) => _same(_clean(t), name)),
            )
            .map((s) => s.coverUrl)
            .nonNulls
            .firstOrNull;
        if (cover != null) return cover;
      }
    }
    return null;
  }

  Future<String?> _searched(LibraryEntry e, String sourceId) async {
    final page = await _ask(
      sourceId,
      (s) => s.search(e.title, 1),
      restWhenSlow: true,
    );
    return page.items
        .where((m) => _same(m.title, e.title))
        .map((m) => m.coverUrl)
        .nonNulls
        .firstOrNull;
  }

  /// [call] on a source, unless it blocked this device or was not
  /// installed less than [rest] ago: asked for each of its 522 manga, a
  /// site that blocks only gets more to block (bcf6a474). The same for a
  /// search that ran out of time when [restWhenSlow].
  Future<T> _ask<T>(
    String id,
    Future<T> Function(MangaSource) call, {
    bool restWhenSlow = false,
  }) async {
    if (_resting[id] case (final until, final error)
        when now().isBefore(until)) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    try {
      return await call(await source(id)).timeout(timeout);
    } on Object catch (e) {
      if (e is UnknownSourceError ||
          isBlockedError(e) ||
          (restWhenSlow && e is TimeoutException)) {
        _resting[id] = (now().add(rest), e);
      }
      rethrow;
    }
  }

  static String _clean(String title) => title.replaceAll(_noise, '');

  static bool _same(String a, String b) =>
      titleSimilarity(a, b) >= lookupTitleScore;
}
