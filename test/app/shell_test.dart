import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/app/shell.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_platform.dart';

KartkaFeature _library(KartkaEnv env) => KartkaFeature(
  id: 'lib',
  tabs: {KartkaTab.library: (_) => const Text('my library')},
  settingsTiles: [(_) => const ListTile(title: Text('Import backup'))],
  routes: [
    GoRoute(
      path: '/probe',
      builder: (context, _) =>
          Text('probe ${KartkaScope.of(context).registry.features.length}'),
    ),
  ],
);

Finder _tab(KartkaTab t) => find.byIcon(tabInfo[t]!.icon);

Future<KartkaRegistry> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final platform = fakePlatform();
  final registry = KartkaRegistry.build(platform, [_library]);
  await tester.pumpWidget(KartkaApp(registry: registry, platform: platform));
  await tester.pumpAndSettle();
  return registry;
}

void main() {
  testWidgets('phone: bottom navigation with five tabs in order', (
    tester,
  ) async {
    await _pump(tester, const Size(400, 800));
    expect(find.byType(NavigationBar), findsOneWidget);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      [for (final d in bar.destinations) (d as NavigationDestination).label],
      ['Library', 'Updates', 'Browse', 'Sources', 'More'],
    );
    expect(find.text('my library'), findsOneWidget);
    // Hidden labels stay spoken (the agent flows tap tabs by name).
    expect(find.bySemanticsLabel(RegExp('^More')), findsOneWidget);

    await tester.tap(_tab(KartkaTab.updates));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Updates is not built yet'), findsOneWidget);

    await tester.tap(_tab(KartkaTab.browse));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Browse is not built yet'), findsOneWidget);

    await tester.tap(_tab(KartkaTab.more));
    await tester.pumpAndSettle();
    expect(find.text('Import backup'), findsOneWidget);
  });

  testWidgets('desktop: the tabs are at the top, keyboard reachable', (
    tester,
  ) async {
    await _pump(tester, const Size(1280, 800));
    expect(find.byType(AppPlaces), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(_tab(KartkaTab.sources));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Sources is not built yet'), findsOneWidget);
    final top = tester.widget<AppPlaces>(find.byType(AppPlaces));
    expect(top.destinations, hasLength(5));
    expect(find.bySemanticsLabel(RegExp('^More')), findsOneWidget);
  });

  testWidgets('feature routes are mounted and see KartkaScope', (tester) async {
    await _pump(tester, const Size(400, 800));
    final context = tester.element(find.byType(NavigationBar));
    expect(KartkaScope.of(context).platform, isNotNull);
    GoRouter.of(context).go('/probe');
    await tester.pumpAndSettle();
    expect(find.text('probe 1'), findsOneWidget);
  });

  testWidgets('More shows an empty state when no tiles exist', (tester) async {
    final platform = fakePlatform();
    final registry = KartkaRegistry.build(platform, []);
    await tester.pumpWidget(KartkaApp(registry: registry, platform: platform));
    await tester.pumpAndSettle();
    await tester.tap(_tab(KartkaTab.more));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Nothing to configure yet'), findsOneWidget);
  });

  testWidgets('the More tab ends with KuhyCredit', (tester) async {
    await _pump(tester, const Size(400, 800));
    expect(find.byType(KuhyCredit), findsNothing);
    await tester.tap(_tab(KartkaTab.more));
    await tester.pumpAndSettle();
    expect(find.byType(KuhyCredit), findsOneWidget);
  });

  testWidgets('the credit link fails quietly with no browser', (tester) async {
    // kuhy's phone has no browser: launchUrl throws (ACTIVITY_NOT_FOUND on
    // Android; no plugin in tests). It must not escape as uncaught.async.
    final calls = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
    });
    await _pump(tester, const Size(400, 800));
    await tester.tap(_tab(KartkaTab.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(KuhyCredit.logoKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(KuhyCredit.panelKey));
    await tester.pumpAndSettle();
    expect(calls, contains('launch'));
    expect(tester.takeException(), isNull);
    expect(find.byKey(KuhyCredit.panelKey), findsNothing);
  });
}
