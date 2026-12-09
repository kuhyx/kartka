/// A `MangaSource` whose requests pass a rate limit the source itself
/// declares (an in-app extension's `rateLimit`), which keeps a permit free
/// for a shown page when the call is background work (`runAsBackground`).
/// Work ahead of the user (page lists of the chapter rows on screen) goes
/// only to such sources: Suwayomi and MangaDex have no such limiter, so
/// fetching ahead there would only add load.
abstract interface class BackgroundPaced;
