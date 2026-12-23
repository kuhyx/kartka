import 'package:kartka/core/source/manga_source.dart';

/// A source whose chapter urls name a chapter only within its manga, or
/// whose page list needs more than the url: AllManga's chapter url is `2`,
/// and which manga it is of stands in the chapter list alone (bcf6a474).
abstract interface class PageAddressed {
  /// What this source's `pages` takes for the chapter at [chapterUrl] of the
  /// manga at [mangaUrl]. Only for that call and what is remembered of it:
  /// marks and downloads keep the chapter's own url.
  String pageAddress(String mangaUrl, String chapterUrl);
}

/// What [source]'s `pages` takes for the chapter at [chapterUrl] of the manga
/// at [mangaUrl]: the url itself, but for a [PageAddressed] one.
String pageAddress(MangaSource source, String mangaUrl, String chapterUrl) =>
    switch (source) {
      final PageAddressed s => s.pageAddress(mangaUrl, chapterUrl),
      _ => chapterUrl,
    };
