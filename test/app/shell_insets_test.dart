import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/app/shell.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_platform.dart';

// Stand-ins sit at the very top of their tab with no AppBar, like the real
// Sources tab: a centred placeholder would pass without any inset.
Widget _top(String text) =>
    Align(alignment: Alignment.topLeft, child: Text(text));

KartkaFeature _tabs(KartkaEnv env) => KartkaFeature(
  id: 'tabs',
  tabs: {
    KartkaTab.library: (_) => _top('library top'),
    KartkaTab.updates: (_) => _top('updates top'),
    KartkaTab.browse: (_) => _top('browse top'),
    KartkaTab.sources: (_) => _top('sources top'),
  },
  settingsTiles: [(_) => const ListTile(title: Text('more top'))],
);

const _statusBar = 40.0;

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  // The status bar: MaterialApp reads padding from the view, so an outer
  // MediaQuery would not reach the tabs.
  tester.view.padding = const FakeViewPadding(top: _statusBar);
  addTearDown(tester.view.reset);
  final platform = fakePlatform();
  final registry = KartkaRegistry.build(platform, [_tabs]);
  await tester.pumpWidget(KartkaApp(registry: registry, platform: platform));
  await tester.pumpAndSettle();
}

Future<void> _expectBelowStatusBar(
  WidgetTester tester,
  KartkaTab tab,
  String content,
) async {
  await tester.tap(find.byIcon(tabInfo[tab]!.icon));
  await tester.pumpAndSettle();
  expect(
    tester.getTopLeft(find.text(content)).dy,
    greaterThanOrEqualTo(_statusBar),
    reason: '$tab content sits under the status bar',
  );
}

void main() {
  for (final (name, size) in [
    ('phone', const Size(400, 800)),
    ('wide', const Size(1280, 800)),
  ]) {
    testWidgets('$name: every tab starts below the status bar', (t) async {
      await _pump(t, size);
      await _expectBelowStatusBar(t, KartkaTab.library, 'library top');
      await _expectBelowStatusBar(t, KartkaTab.updates, 'updates top');
      await _expectBelowStatusBar(t, KartkaTab.browse, 'browse top');
      await _expectBelowStatusBar(t, KartkaTab.sources, 'sources top');
      await _expectBelowStatusBar(t, KartkaTab.more, 'more top');
    });
  }

  testWidgets('wide: the tabs start below the status bar', (t) async {
    await _pump(t, const Size(1280, 800));
    expect(
      t.getTopLeft(find.byType(AppPlaces)).dy,
      greaterThanOrEqualTo(_statusBar),
    );
  });
}
