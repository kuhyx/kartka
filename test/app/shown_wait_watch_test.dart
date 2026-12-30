import 'package:crdt_sync_flutter/crdt_sync_flutter.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/app_errors.dart';
import 'package:kartka/app/shown_wait_watch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final watches = find.byType(WaitWatch, skipOffstage: false);
  final bars = find.byType(LinearProgressIndicator, skipOffstage: false);

  Future<NavigatorState> pump(WidgetTester tester, Widget loader) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: Scaffold(body: loader),
      ),
    );
    return nav.currentState!;
  }

  testWidgets('a loader on screen is timed', (tester) async {
    await pump(
      tester,
      const ShownWaitWatch(
        operation: 'details.refresh',
        child: LinearProgressIndicator(),
      ),
    );
    expect(watches, findsOneWidget);
    expect(tester.widget<WaitWatch>(watches).operation, 'details.refresh');
  });

  testWidgets('a page covered by a pushed route stops timing, and '
      'starts again when it is shown', (tester) async {
    final nav = await pump(
      tester,
      const ShownWaitWatch(
        operation: 'details.refresh',
        child: LinearProgressIndicator(),
      ),
    );
    final route = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('reader')),
    );
    nav.push(route);
    await tester.pumpAndSettle();
    expect(watches, findsNothing);
    // The loader itself stays, so the page looks the same when uncovered.
    expect(bars, findsOneWidget);
    nav.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(watches, findsOneWidget);
  });

  testWidgets('centered shows a spinner under the watch', (tester) async {
    await pump(tester, const ShownWaitWatch.centered('library.load'));
    expect(watches, findsOneWidget);
    expect(find.byType(AppProgress), findsOneWidget);
  });

  // library.load a133bbb8: opened with the display off, the app is paused
  // before its first screen. No frame replaces the spinner then, and the
  // 5 s "still waiting" report counted a wait nobody saw.
  testWidgets('a loader first built while the app is off screen reports no '
      'wait, and is timed once the app is shown', (tester) async {
    final binding = tester.binding;
    final flutterBefore = FlutterError.onError;
    final asyncBefore = PlatformDispatcher.instance.onError;
    SharedPreferences.setMockInitialValues({});
    final errors = await tester.runAsync(
      () => installAppErrors(kartkaErrorsConfig(build: 1, version: 'test')),
    );
    FlutterError.onError = flutterBefore;
    PlatformDispatcher.instance.onError = asyncBefore;
    addTearDown(() => AppErrors.instance = null);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );

    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(binding.handleAppLifecycleStateChanged);
    // runApp's warm-up frame is drawn even then; no other one is.
    binding.scheduleForcedFrame();
    await pump(tester, const ShownWaitWatch.centered('library.load'));
    expect(find.byType(AppProgress), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(errors!.queue.entries.map((e) => e.error), isEmpty);

    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await tester.pump();
    expect(watches, findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(errors.queue.entries.single.operation, 'library.load');
    await tester.pumpWidget(const SizedBox());
  });
}
