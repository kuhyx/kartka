import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/fit_pages.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  int count, {
  Size window = const Size(360, 400),
}) async {
  tester.view
    ..physicalSize = window
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FitPages(
          itemCount: count,
          itemBuilder: (_, i) => Text('item $i'),
        ),
      ),
    ),
  );
}

final _cell = find.descendant(
  of: find.byType(Row),
  matching: find.byType(SizedBox),
);

void main() {
  testWidgets('one page shows no dots and no counter', (tester) async {
    await _pump(tester, 3);
    expect(find.byKey(const ValueKey<String>('fit-grid-dot-0')), findsNothing);
    expect(find.byKey(const ValueKey<String>('fit-grid-pages')), findsNothing);
    expect(find.text('item 2'), findsOneWidget);
  });

  testWidgets('a wide window gets more cells, not wider ones', (tester) async {
    await _pump(tester, 20, window: const Size(3840, 2000));
    final cells = tester.widgetList<SizedBox>(
      find.ancestor(of: find.textContaining('item'), matching: _cell),
    );
    expect(cells, hasLength(20));
    for (final cell in cells) {
      expect(cell.width, inInclusiveRange(200, FitPages.maxCell));
    }
  });

  testWidgets('several pages show dots; a swipe moves the current dot', (
    tester,
  ) async {
    await _pump(tester, 60);
    Color? dot(int i) {
      final found = find.byKey(ValueKey<String>('fit-grid-dot-$i'));
      return tester.widget<AppDot>(found).color;
    }

    final first = dot(0);
    expect(dot(1), isNot(first));
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 2000);
    await tester.pumpAndSettle();
    expect(dot(1), first);
    expect(dot(0), isNot(first));
  });

  testWidgets('many pages swap the dots for an N / M counter', (tester) async {
    await _pump(tester, 3000);
    expect(find.byKey(const ValueKey<String>('fit-grid-dot-0')), findsNothing);
    final counter = find.byKey(const ValueKey<String>('fit-grid-pages'));
    expect(tester.widget<Text>(counter).data, startsWith('1 / '));
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 2000);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(counter).data, startsWith('2 / '));
  });
}
