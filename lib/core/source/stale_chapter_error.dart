/// The source no longer knows this chapter by the URL kartka stored: an
/// extension update changed its chapter URLs (MangaFire's API move made
/// them bare ids and answers the old web paths with "Refresh manga",
/// 0f208fb6). The manga's fresh chapter list has the chapter under its
/// new URL. Sources throw an error implementing it; the reader tests for
/// it without importing any source.
abstract interface class StaleChapterError implements Exception;
