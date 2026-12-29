import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/app/screen_observer.dart';
import 'package:kartka/core/source/user_quiet.dart';

/// Holds the source check back while the app has something better to do: a
/// chapter is open or the user taps around. Off the screen the check goes on
/// only in the time Android gives it ([startJob]).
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

  /// How often the check was held so far: a call that failed while this
  /// grew says nothing about its source.
  int get pauses => _pauses;
  var _pauses = 0;

  var _reading = false;
  var _job = false;

  void Function()? _onLeave;
  var _change = Completer<void>();

  bool get _shown => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  bool get _open => _shown ? !_reading : _job;

  void _changed() {
    final change = _change;
    _change = Completer();
    change.complete();
  }

  void _leave() {
    _pauses++;
    _onLeave?.call();
  }

  @override
  void screenChanged(String pattern) {
    final reading = pattern == readRoutePattern;
    if (reading && !_reading) _pauses++;
    _reading = reading;
    _changed();
  }

  /// Android's time for the check starts: it goes on off the screen too.
  void startJob() {
    _job = true;
    _changed();
  }

  /// That time is over: off the screen the check stops now.
  void endJob() {
    if (!_job) return;
    _job = false;
    if (!_shown) _leave();
    _changed();
  }

  /// Runs [body] while counting every time the check must stop because the
  /// app is off the screen, and calls [onLeave] then.
  Future<T> watch<T>(
    Future<T> Function() body, {
    void Function()? onLeave,
  }) async {
    _onLeave = onLeave;
    final listener = AppLifecycleListener(
      onHide: () {
        if (!_job) _leave();
      },
      onStateChange: (_) => _changed(),
    );
    try {
      return await body();
    } finally {
      _onLeave = null;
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
      await ready();
    }
    return lost;
  }

  /// Completes once the check may send its next request; call it inside
  /// [watch], which sees the app leave and come back.
  Future<void> ready() async {
    while (true) {
      while (!_open) {
        await _change.future;
      }
      final held = _pauses;
      if (_shown) await quiet?.call()?.idle();
      if (held == _pauses && _open) return;
    }
  }
}
