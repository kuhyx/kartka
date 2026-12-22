import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/library/cover_finder.dart';
import 'package:kartka/library/ports.dart';

/// Fetches the covers whose stored url cannot load on this device, one at
/// a time behind everything shown, so they are there before the grid is
/// scrolled to them (612 of 713 were such urls, bcf6a474). A cover found
/// once is not asked for again.
class CoverBackfill implements LibraryStartTask {
  /// Fills what [missing] lists through [fetch].
  new({
    required this.missing,
    required this.fetch,
    this.foreground,
    this.wait = Future<void>.delayed,
  });

  /// The urls to fetch ([CoverFinder.missing]).
  final Future<List<String>> Function() missing;

  /// Fetches and keeps one cover (`CoverCache.get`).
  final Future<Object?> Function(String url) fetch;

  /// Completes once the app is on screen; it has no network when not.
  final Future<void> Function()? foreground;

  /// Waits a duration (tests pass a no-op).
  final Future<void> Function(Duration) wait;

  /// Between the first library paint and the first fetch.
  static const settle = Duration(seconds: 10);

  /// After a fetch that found no network.
  static const offline = Duration(seconds: 30);

  bool _running = false;

  @override
  Future<void> start() async {
    if (_running) return;
    _running = true;
    try {
      final urls = await missing();
      if (urls.isEmpty) return;
      await wait(settle);
      for (final url in urls) {
        await foreground?.call();
        try {
          await fetch(url);
        } on Object catch (e) {
          // Asked for again when shown, and on the next launch.
          if (isOfflineError(e)) await wait(offline);
        }
      }
    } finally {
      _running = false;
    }
  }
}
