/// Time Android gives the app off the screen: once a day, on the charger,
/// with a network (`SourceCheckJob.kt`).
abstract interface class BackgroundJob {
  /// Runs [work] whenever such a time starts; it may end early. [stop] runs
  /// when Android takes the time back first: the app can end right after it.
  Future<void> serve({
    required Future<void> Function() work,
    required Future<void> Function() stop,
  });
}
