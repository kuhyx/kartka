import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stand_in.dart';

/// What a source that blocks this device throws.
class FakeBlock implements Exception {
  /// The one block.
  const new();

  @override
  String toString() => 'site.test blocks this network (Cloudflare)';
}

/// Reads a chapter its own source blocks as [other]'s chapter at the same
/// url; with no [other] the block is the error.
class FakeStandIns implements StandInPages {
  /// Stands in with [other].
  new([this.other]);

  /// The source the pages come from instead.
  MangaSource? other;

  /// Ids of the sources that blocked.
  final Set<String> blocks = {};

  /// The `fresh` of every call.
  final List<bool> freshCalls = [];

  /// Runs once the search began, before its answer.
  void Function()? onSearch;

  @override
  bool blocked(String sourceId) => blocks.contains(sourceId);

  @override
  Future<List<PageRef>> pages(
    MangaKey key,
    MangaSource own,
    String chapterUrl,
    PageFetch fetch, {
    bool fresh = false,
    void Function()? onStandIn,
  }) async {
    freshCalls.add(fresh);
    try {
      return await fetch(own, chapterUrl);
    } on Object catch (e) {
      if (!isBlockedError(e)) rethrow;
      blocks.add(own.ref.id);
      onStandIn?.call();
      onSearch?.call();
      final from = other;
      if (from == null) rethrow;
      return await fetch(from, chapterUrl);
    }
  }
}
