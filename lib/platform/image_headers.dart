/// Extra request headers for image URLs (cover art and pages).
///
/// Sources whose image hosts need e.g. a `Referer` provide one through
/// `KartkaFeature.services`; `PageImageLoader` merges every registered
/// provider, then the `PageRef`'s own headers win.
abstract interface class ImageHeaders {
  /// Headers to send when fetching [url]; empty when this provider does not
  /// recognise the host.
  Map<String, String> forUrl(String url);
}

/// [ImageHeaders] of a site that gives an image its address only when it is
/// asked for; `PageImageLoader` asks before it fetches.
abstract interface class ImageAddress implements ImageHeaders {
  /// Where the image of the page [url] is now; null when [url] is no page
  /// of this site.
  Future<Uri?> imageAt(Uri url);
}
