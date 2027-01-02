import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/app_errors.dart';
import 'package:kartka/app/error_hooks.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/app/scope.dart';
import 'package:kartka/app/screen_observer.dart';
import 'package:kartka/app/shell.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/platform/platform.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kartka/app/scope.dart';

/// Builds the router: one branch per shell tab, then every feature route.
GoRouter buildRouter(KartkaRegistry registry) => GoRouter(
  initialLocation: '/${KartkaTab.library.name}',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => KartkaShell(shell: shell),
      branches: [
        for (final tab in KartkaTab.values)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/${tab.name}',
                builder: (context, _) => _tabBody(context, registry, tab),
              ),
            ],
          ),
      ],
    ),
    ...registry.routes,
  ],
);

Widget _tabBody(BuildContext context, KartkaRegistry registry, KartkaTab tab) {
  if (tab == KartkaTab.more) {
    final filled = registry.tab(tab);
    return filled?.call(context) ?? MoreTab(tiles: registry.settingsTiles);
  }
  return registry.tab(tab)?.call(context) ?? TabPlaceholder(tab);
}

/// The Kartka app: shared theme, registry scope, router.
class KartkaApp extends StatefulWidget {
  /// Runs [registry] on [platform].
  const new({required this.registry, required this.platform, super.key});

  /// Every feature.
  final KartkaRegistry registry;

  /// Platform services.
  final KartkaPlatform platform;

  @override
  State<KartkaApp> createState() => _KartkaAppState();
}

class _KartkaAppState extends State<KartkaApp> {
  late final GoRouter _router = buildRouter(widget.registry);
  late final VoidCallback _stopReporting;
  late final DiagnosticsLog _log = DiagnosticsLog.of(
    widget.platform.diagnostics,
  );
  final Stopwatch _sinceTouch = Stopwatch();
  late final AppLifecycleListener _lifecycle;

  /// The user is here: searches nobody waits for keep off the sources.
  void _present() {
    for (final quiet in widget.registry.all<UserQuiet>()) {
      quiet.touched();
    }
  }

  /// A finger went down: the host holds downloads back for a few seconds, so
  /// none sits in a source's limiter when a tap opens a chapter (4737fcec).
  /// At most twice a second.
  void _touched(PointerDownEvent _) {
    _present();
    final host = widget.platform.extensions;
    if (host == null) return;
    if (_sinceTouch.isRunning &&
        _sinceTouch.elapsed < const Duration(milliseconds: 500)) {
      return;
    }
    _sinceTouch
      ..reset()
      ..start();
    unawaited(host.touch().then<void>((_) {}, onError: (Object _) {}));
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _present);
    _stopReporting = reportScreens(
      _router,
      () => [
        DiagnosticsRouteObserver(_log),
        ...errorRouteObservers(),
        ...widget.registry.all<ScreenObserver>(),
      ],
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stopReporting();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KartkaScope(
    registry: widget.registry,
    platform: widget.platform,
    child: MaterialApp.router(
      title: 'Kartka',
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      routerConfig: _router,
      // Hidden engine views (Android) mount beside the routes; every
      // route's error snackbars are reported (lib/app/error_hooks.dart).
      builder: (_, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _touched,
        child: ReportingScaffoldMessenger(
          reporter: ErrorReporter.of(_log),
          child: widget.platform.browser.host(
            ClearFocus(child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
    ),
  );
}
