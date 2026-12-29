import 'dart:async';

import 'package:flutter/widgets.dart';

/// Completes when the app is on screen: at once with false if it is now,
/// else later with true.
Future<bool> untilForeground() {
  bool shown(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;
  if (shown(WidgetsBinding.instance.lifecycleState)) {
    return Future.syncValue(false);
  }
  final back = Completer<bool>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onStateChange: (s) {
      if (!shown(s) || back.isCompleted) return;
      back.complete(true);
      listener.dispose();
    },
  );
  return back.future;
}

/// Completes when the app has a screen: Android can start it without one,
/// for a job (AppEngine.kt), and it is `detached` then.
Future<void> untilFirstScreen() async {
  bool none(AppLifecycleState? s) =>
      s == null || s == AppLifecycleState.detached;
  if (!none(WidgetsBinding.instance.lifecycleState)) return;
  final opened = Completer<void>();
  final listener = AppLifecycleListener(
    onStateChange: (s) {
      if (!none(s) && !opened.isCompleted) opened.complete();
    },
  );
  await opened.future;
  listener.dispose();
}
