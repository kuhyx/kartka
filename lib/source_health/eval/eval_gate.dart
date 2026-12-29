import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/app/screen_observer.dart';
import 'package:kartka/app/until_foreground.dart';
import 'package:kartka/core/source/user_quiet.dart';

/// Holds the source check back while the app has something better to do: a
/// chapter is open, the app is off the screen, or the user taps around.
class EvalGate implements ScreenObserver {
  /// Creates the gate; [quiet] is the app's touch clock, if it has one, and
  /// [online] says whether the phone has a network.
  new({
    required this.online,
    this.quiet,
    this.networkPause = const Duration(seconds: 30),
  });

  /// Whether the phone has a network right now.
  final Future<bool> Function() online;

  /// Rest between two looks at a lost network.
  final Duration networkPause;

  /// The app's touch clock.
  final UserQuiet? Function()? quiet;

  Completer<void>? _reading;

  /// How often the check was held so far: a call that failed while this
  /// grew says nothing about its source.
  int get pauses => _pauses;
  var _pauses = 0;

  @override
  void screenChanged(String pattern) {
    if (pattern == readRoutePattern) {
      if (_reading == null) _pauses++;
      _reading ??= Completer();
    } else {
      _reading?.complete();
      _reading = null;
    }
  }

  /// Runs [body] while counting every time the app leaves the screen, and
  /// calls [onHide] then.
  Future<T> watch<T>(
    Future<T> Function() body, {
    void Function()? onHide,
  }) async {
    final listener = AppLifecycleListener(
      onHide: () {
        _pauses++;
        onHide?.call();
      },
    );
    try {
      return await body();
    } finally {
      listener.dispose();
    }
  }

  /// Whether the phone had no network just now: a call that failed then says
  /// nothing about its source. Completes once there is a network again.
  Future<bool> lostNetwork() async {
    var lost = false;
    while (!await online()) {
      lost = true;
      await Future<void>.delayed(networkPause);
      await untilForeground();
    }
    return lost;
  }

  /// Completes once the check may send its next request.
  Future<void> ready() async {
    while (true) {
      final held = _pauses;
      await untilForeground();
      await _reading?.future;
      await quiet?.call()?.idle();
      if (held == _pauses && _reading == null) return;
    }
  }
}
