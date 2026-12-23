import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/core/source/unknown_source_error.dart';

/// What a source that blocks this device throws.
class FakeBlock implements Exception {
  /// The one block.
  const new();

  @override
  String toString() => 'site.test blocks this network (Cloudflare)';
}

/// Reads a chapter its own source blocks, or that has no source, as
/// [other]'s chapter at the same url; with no [other] that is the error.
class FakeStandIns implements StandInPages {
  /// Stands in with [other].
  new([this.other]);

  /// The source the pages come from instead.
  MangaSource? other;

  /// Ids of the sources that blocked.
  final Set<String> blocks = {};

  /// Hosts of the images that were refused.
  final Set<String> imageless = {};

  /// The `fresh` of every call.
  final List<bool> freshCalls = [];

  /// Runs once the search began, before its answer.
  void Function()? onSearch;

  /// Said of the stand-in's pages: they are of another part.
  String? note;

  /// The answer of [whyNone].
  String? why;

  @override
  String? whyNone(MangaKey key) => why;

  @override
  String? imageFailed(MangaKey key, PageRef page, Object error) {
    if (!isBlockedError(error)) return null;
    final id = Uri.parse(page.imageUrl).host;
    imageless.add(id);
    return id;
  }

  @override
  bool blocked(String sourceId) => blocks.contains(sourceId);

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
    freshCalls.add(fresh);
    if (other case final from? when imageless.isNotEmpty) {
      onStandIn?.call();
      if (note case final n?) onNear?.call(n);
      return await fetch(from, chapterUrl);
    }
    try {
      if (own == null) throw UnknownSourceError(splitMangaKey(key).$1);
      return await fetch(own, chapterUrl);
    } on Object catch (e) {
      if (own != null) {
        if (!isBlockedError(e)) rethrow;
        blocks.add(own.ref.id);
      }
      onStandIn?.call();
      onSearch?.call();
      final from = other;
      if (from == null) rethrow;
      if (note case final n?) onNear?.call(n);
      return await fetch(from, chapterUrl);
    }
  }
}
