import 'package:kartka/core/models/manga_key.dart';

/// A chapter the user may open next.
typedef LikelyChapter = ({MangaKey key, String chapterUrl});

/// Fetches a chapter's page list and first images ahead, so the reader
/// opens it without waiting (971debc8). The reader registers one as a
/// service; screens that lead into the reader without the details screen
/// (the Updates sheet) ask it when the user is about to pick a chapter.
abstract interface class ChapterWarmer {
  /// Starts warming [chapterUrl] of [key] in the background; never throws.
  void warmChapter(MangaKey key, String chapterUrl);

  /// Fetches the page lists of [chapters] one after another, behind
  /// everything the user waits for; never throws. For chapters no one
  /// picked yet: three warmed as shown calls with their images took a full
  /// source window for 6 s, and a tap on another chapter waited behind them
  /// (d4a6f1c5). [warmChapter] brings the images once one is picked.
  void warmLikely(List<LikelyChapter> chapters);
}
