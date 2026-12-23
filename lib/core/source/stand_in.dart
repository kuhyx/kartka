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
/// manga, refuses the home network, so none of them opened (bcf6a474). Also
/// when the site no longer has the chapter (`isMissingChapterError`), or its
/// source is not installed on this device.
///
/// The library entry, its progress and its read marks stay on the original
/// manga and chapter: only the pages come from elsewhere. One service for
/// the reader and the downloads, so a block one of them met is known to both.
abstract interface class StandInPages {
  /// The pages of [chapterUrl] of [key]: from [own] through [fetch], or
  /// from a stand-in when [own] cannot give them (null: not installed).
  /// [own] is not asked again for a while after a block, unless [fresh]
  /// (Retry). [onStandIn] is called when the search for one begins.
  ///
  /// With [onNear], a chapter no source has is answered with the nearest
  /// part of the same one, and [onNear] gets the words that say so: they
  /// have to be shown. Without it (downloads) that is a failure.
  ///
  /// Throws [own]'s error when no other source has the chapter, an
  /// `UnknownSourceError` for a null [own].
  Future<List<PageRef>> pages(
    MangaKey key,
    MangaSource? own,
    String chapterUrl,
    PageFetch fetch, {
    bool fresh = false,
    void Function()? onStandIn,
    void Function(String note)? onNear,
  });

  /// Tells that [page] of [key] failed with [error]. When its site refuses
  /// this device the images, though its page list came, the source is put
  /// aside for this manga and its id returned: [pages] then looks elsewhere,
  /// and brings the refused pages again only when no other source has them.
  /// Null for any other failure.
  String? imageFailed(MangaKey key, PageRef page, Object error);

  /// Why the last search for a stand-in of [key] found none, one line per
  /// source asked; null when it found one or there was none. For the check
  /// that opens every manga (`lib/open_check/`), not for the reader.
  String? whyNone(MangaKey key);

  /// Whether [sourceId] blocked this device lately.
  bool blocked(String sourceId);
}
