import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show WaitWatch;
import 'package:material_ui/material_ui.dart';

/// A [WaitWatch] that times its loader only while the loader is on screen.
///
/// The shared watch times from mount to unmount. A page stays mounted when
/// a route is pushed over it (the reader over a manga's details) or its tab
/// is left, and a loader there kept timing a wait nobody saw: a
/// `details.refresh` reported from the reader's route (13c3c635), or a
/// 153 s one. The navigator turns tickers off for a covered page and the
/// shell for a hidden tab, so [TickerMode] says whether the loader shows.
/// Uncovered, the watch starts again: what is still loading is a new wait.
///
/// The shared watch also stops when the app leaves the screen, but not when
/// the app was never on it: opened with the display off, it is paused before
/// its first screen, no frame replaces the loader, and the 5 s "still
/// waiting" report counted that (library.load a133bbb8). So the first watch
/// waits until the app is shown.
class ShownWaitWatch extends StatefulWidget {
  /// Times [child] as a wait on [operation] while it is shown.
  const new({required this.operation, required this.child, super.key});

  /// Times a centred spinner, the usual full-page loader.
  const new centered(this.operation, {super.key})
    : child = const Center(child: CircularProgressIndicator());

  /// What the user waits for (`WaitWatch.operation`).
  final String operation;

  /// The loader, shown covered or not.
  final Widget child;

  @override
  State<ShownWaitWatch> createState() => _ShownWaitWatchState();
}

class _ShownWaitWatchState extends State<ShownWaitWatch>
    with WidgetsBindingObserver {
  /// Whether the app was on screen since this loader was built; from then on
  /// [WaitWatch] follows the app's state itself.
  bool _seen = false;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _seen = state == null || state == AppLifecycleState.resumed;
    if (!_seen) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_seen || state != AppLifecycleState.resumed) return;
    WidgetsBinding.instance.removeObserver(this);
    setState(() => _seen = true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_seen || !TickerMode.valuesOf(context).enabled) return widget.child;
    return WaitWatch(operation: widget.operation, child: widget.child);
  }
}
