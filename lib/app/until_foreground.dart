import 'dart:async';

import 'package:flutter/widgets.dart';

/// Completes at once while the app is on screen, else when it is again.
Future<void> untilForeground() {
  bool shown(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;
  if (shown(WidgetsBinding.instance.lifecycleState)) return Future.value();
  final back = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onStateChange: (s) {
      if (!shown(s) || back.isCompleted) return;
      back.complete();
      listener.dispose();
    },
  );
  return back.future;
}
