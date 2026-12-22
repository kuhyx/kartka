import 'dart:async';
import 'dart:typed_data';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';

/// Loads the bytes of an image url.
typedef ImageLoad = Future<Uint8List> Function(String url);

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
  /// before, else the one the source gives now, else the one MangaDex has
  /// for the same title. Throws the first error when none loads.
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
      return await _find(url);
    } on Object catch (e, s) {
      if (page != null) return page;
      final (error, stack) = first ?? (e, s);
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<Uint8List> _find(String url) async {
    final entry = (await entries())
        .where((e) => !e.removed && e.coverUrl == url)
        .firstOrNull;
    if (entry == null) throw StateError('no library entry has this cover');
    final key = '$prefix${entry.key}';
    (Object, StackTrace)? first;
    for (final (ask, own) in [
      (() => kv.get(key), false),
      (() => _ownCover(entry), true),
      (() => _namesakeCover(entry), false),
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
      (await (await source(e.sourceId)).details(e.mangaUrl)).coverUrl;

  /// The cover MangaDex has for the very same title: for an entry whose
  /// site is dead or has no extension. A near match is not used, as it
  /// would show another manga's cover.
  Future<String?> _namesakeCover(LibraryEntry e) async {
    final title = _plain(e.title);
    if (title.isEmpty) return null;
    final found = await (await source('mangadex')).search(e.title, 1);
    return found.items
        .where((m) => _plain(m.title) == title)
        .firstOrNull
        ?.coverUrl;
  }

  static String _plain(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
}
