import 'package:kartka/core/models/models.dart';

/// A source that can list the chapters it already holds without asking the
/// site again (a Suwayomi server's database), so a screen with nothing to
/// read shows them while the full refresh runs (details.refresh, 2d26b6d5).
abstract interface class StoredChapters {
  /// Chapters of the manga at [mangaUrl] the source holds now, newest
  /// first; empty when it has none. Never refreshes from the site.
  Future<List<ChapterInfo>> storedChapters(String mangaUrl);
}
