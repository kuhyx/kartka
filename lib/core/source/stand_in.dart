import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';

/// Fetches the page list of [chapterUrl] on [source] (through the reader's
/// cache, or straight from the source for a download).
typedef PageFetch = Future<List<PageRef>> Function(
  MangaSource source,
  String chapterUrl,
);

/// Reads a chapter from another installed source when its own site blocks
/// this device (`isBlockedError`): MangaFire, the source of 522 of 713
/// manga, refuses the home network, so none of them opened (bcf6a474).
///
/// The library entry, its progress and its read marks stay on the original
/// manga and chapter: only the pages come from elsewhere. One service for
/// the reader and the downloads, so a block one of them met is known to both.
abstract interface class StandInPages {
  /// The pages of [chapterUrl] of [key]: from [own] through [fetch], or
  /// from a stand-in when [own] blocks this device. [own] is not asked again
  /// for a while after a block, unless [fresh] (Retry). [onStandIn] is
  /// called when the search for one begins.
  ///
  /// Throws [own]'s error when no other source has the chapter.
  Future<List<PageRef>> pages(
    MangaKey key,
    MangaSource own,
    String chapterUrl,
    PageFetch fetch, {
    bool fresh = false,
    void Function()? onStandIn,
  });

  /// Whether [sourceId] blocked this device lately.
  bool blocked(String sourceId);
}
