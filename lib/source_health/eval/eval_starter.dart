import 'dart:async';

import 'package:kartka/app/screen_observer.dart';

/// Starts the source check from the app's first screen, and looks again
/// while the app stays open: Android can keep one process alive for weeks,
/// and the first look may have found no network.
class EvalStarter implements ScreenObserver {
  /// Creates the starter of [run], which itself skips fresh results.
  new(this.run, {this.now = DateTime.now});

  /// Rest between two looks.
  static const rest = Duration(hours: 6);

  /// The check.
  final Future<void> Function() run;

  /// The clock.
  final DateTime Function() now;

  DateTime? _last;

  @override
  void screenChanged(String pattern) {
    final last = _last;
    final at = now();
    if (last != null && at.difference(last) < rest) return;
    _last = at;
    unawaited(run());
  }
}
