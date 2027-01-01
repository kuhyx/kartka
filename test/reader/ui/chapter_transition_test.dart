import 'package:design_system/testing.dart';
import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show WaitWatch;
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/ui/chapter_transition.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required bool forward,
    String? target,
    String? error,
    VoidCallback? onRetry,
    bool loading = false,
    bool checking = false,
    bool onScreen = true,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ChapterTransition(
          forward: forward,
          currentName: 'Ch. 5',
          targetName: target,
          error: error,
          onRetry: onRetry,
          loading: loading,
          checking: checking,
          onScreen: onScreen,
        ),
      ),
    ),
  );

  testWidgets('a neighbour on its way shows progress, no button', (
    tester,
  ) async {
    await pump(tester, forward: true, target: 'Ch. 6');
    expect(spokenIcon('Next'), findsOneWidget);
    expect(find.text('Ch. 6'), findsOneWidget);
    expect(find.byType(AppProgress), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.text('Finished'), findsNothing);
    await pump(tester, forward: false, target: 'Ch. 4');
    expect(spokenIcon('Previous'), findsOneWidget);
    expect(find.text('Ch. 4'), findsOneWidget);
  });

  testWidgets('a failed neighbour explains and retries from the keyboard', (
    tester,
  ) async {
    var retried = 0;
    await pump(
      tester,
      forward: true,
      target: 'Ch. 6',
      error: 'Timed out after 30 s.',
      onRetry: () => retried++,
    );
    expect(spokenIcon('Could not open'), findsOneWidget);
    expect(find.text('Ch. 6'), findsOneWidget);
    expect(find.text('Timed out after 30 s.'), findsOneWidget);
    expect(find.byType(AppProgress), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(retried, 1);
  });

  testWidgets('no neighbour says so and has no button', (tester) async {
    await pump(tester, forward: true);
    expect(find.text('Finished'), findsNothing);
    expect(find.text('Ch. 5'), findsOneWidget);
    expect(spokenIcon('No more chapters'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    await pump(tester, forward: false);
    expect(spokenIcon('Start of, no previous chapter'), findsOneWidget);
    expect(find.text('Ch. 5'), findsOneWidget);
  });

  testWidgets('an unknown next chapter still loads or fails', (tester) async {
    await pump(tester, forward: true, loading: true);
    expect(find.byType(AppProgress), findsOneWidget);
    expect(
      find.bySemanticsLabel('Looking for the next chapter'),
      findsOneWidget,
    );
    expect(spokenIcon('No more chapters'), findsNothing);
    await pump(tester, forward: true, error: 'Offline.', onRetry: () {});
    expect(spokenIcon('Could not open'), findsOneWidget);
    expect(find.text('Ch. 5'), findsNothing);
    expect(find.text('Offline.'), findsOneWidget);
    expect(spokenIcon('Retry'), findsOneWidget);
    expect(
      tester.getSize(find.byType(IconButton)).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('only an on-screen spinner is timed (19643be5)', (tester) async {
    await pump(tester, forward: true, target: 'Ch. 6', onScreen: false);
    expect(find.byType(AppProgress), findsOneWidget);
    expect(find.byType(WaitWatch), findsNothing);
    await pump(tester, forward: true, target: 'Ch. 6');
    expect(find.byType(WaitWatch), findsOneWidget);
  });

  testWidgets('the end of a stored list notes the check, no spinner '
      '(19643be5)', (tester) async {
    await pump(tester, forward: true, checking: true);
    expect(spokenIcon('No more chapters'), findsOneWidget);
    expect(find.text('Checking'), findsOneWidget);
    expect(find.byType(AppProgress), findsNothing);
    expect(find.byType(WaitWatch), findsNothing);
    await pump(tester, forward: false, checking: true);
    expect(find.text('Checking'), findsNothing);
  });

  testWidgets('WCAG 2.2 AAA: on its way, failed and finished', (tester) async {
    Future<void> show({String? target, String? error}) => tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: Scaffold(
          body: ChapterTransition(
            forward: true,
            currentName: 'Ch. 5',
            targetName: target,
            error: error,
            onRetry: () {},
          ),
        ),
      ),
    );
    await show(target: 'Ch. 6');
    await expectWcagAaa(tester);
    await show(target: 'Ch. 6', error: 'HTTP 503');
    await tester.pump(const Duration(seconds: 1));
    await expectWcagAaa(tester);
    await show();
    await tester.pump(const Duration(seconds: 1));
    await expectWcagAaa(tester);
  });
}
