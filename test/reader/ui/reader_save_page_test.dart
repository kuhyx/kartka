import 'package:design_system/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/logic/reader_mode.dart';
import 'package:kartka/reader/ui/reader_page_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import 'reader_harness.dart';

void main() {
  late ReaderHarness h;

  setUp(() => h = ReaderHarness());

  Future<void> open(WidgetTester tester, ReaderMode mode) async {
    await h.prefs.setModeFor('fake|/m/1', mode);
    await h.pump(tester);
  }

  Future<void> hold(WidgetTester tester) async {
    await tester.longPress(find.byType(ReaderPageImage).first);
    await h.settle(tester);
  }

  testWidgets('holding a page and tapping save saves that page', (
    tester,
  ) async {
    await open(tester, ReaderMode.pagedLtr);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await h.settle(tester);
    await tester.longPressAt(const Offset(400, 300));
    await h.settle(tester);
    expect(h.system.saved, isEmpty, reason: 'only the button saves');
    await expectWcagAaa(tester);
    await tester.tap(spokenIcon('Save image'));
    await h.settle(tester);
    expect(h.system.saved, [('Ch. 2 - 002.png', 'image/png')]);
    expect(spokenIcon('Saved'), findsOneWidget);
    expect(find.text('Pictures/Kartka'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a webtoon page is saved the same way', (tester) async {
    await open(tester, ReaderMode.webtoon);
    await hold(tester);
    await tester.tap(spokenIcon('Save image'));
    await h.settle(tester);
    expect(h.system.saved, [('Ch. 2 - 001.png', 'image/png')]);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('closing the sheet saves nothing', (tester) async {
    await open(tester, ReaderMode.pagedLtr);
    await hold(tester);
    await tester.tapAt(const Offset(400, 50));
    await h.settle(tester);
    expect(spokenIcon('Save image'), findsNothing);
    expect(h.system.saved, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a failed save says why', (tester) async {
    h.system.saveError = StateError('disk full');
    await open(tester, ReaderMode.pagedLtr);
    await hold(tester);
    await tester.tap(spokenIcon('Save image'));
    await h.settle(tester);
    expect(find.textContaining('disk full'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a page that failed to load offers no save', (tester) async {
    final bytes = Future<Uint8List>.error(StateError('gone'))..ignore();
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPageImage(
          bytes: bytes,
          pageNumber: 1,
          onRetry: () {},
          onHold: (_) => fail('nothing to save'),
        ),
      ),
    );
    await tester.pump();
    await tester.longPress(find.text('1'));
  });

  testWidgets('the keyboard reaches the page actions', (tester) async {
    await open(tester, ReaderMode.pagedLtr);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await h.settle(tester);
    await expectWcagAaa(tester);
    await tester.tap(spokenIcon('Save or translate page'));
    await h.settle(tester);
    expect(spokenIcon('Save image'), findsOneWidget);
  });
}
