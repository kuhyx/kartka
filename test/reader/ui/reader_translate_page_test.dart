import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/translate_refusal.dart';
import 'package:kartka/reader/logic/reader_mode.dart';
import 'package:kartka/reader/ui/page_sheet.dart';
import 'package:kartka/reader/ui/reader_page_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import '../support/fakes.dart';
import 'reader_harness.dart';

void main() {
  late ReaderHarness h;

  /// The same picture under another identity: what the PC sends back.
  final english = Uint8List.fromList(onePixelPng);

  setUp(() => h = ReaderHarness());

  Future<void> open(
    WidgetTester tester, [
    ReaderMode mode = ReaderMode.pagedLtr,
  ]) async {
    await h.prefs.setModeFor('fake|/m/1', mode);
    await h.pump(tester);
  }

  Future<void> choose(WidgetTester tester, String button) async {
    await tester.longPress(find.byType(ReaderPageImage).first);
    await h.settle(tester);
    await tester.tap(spokenIcon(button));
    await h.settle(tester);
  }

  /// The bytes the first page is drawn from.
  Future<Uint8List> shown(WidgetTester tester) =>
      tester.widget<ReaderPageImage>(find.byType(ReaderPageImage).first).bytes;

  for (final mode in [ReaderMode.pagedLtr, ReaderMode.webtoon]) {
    testWidgets('a held page turns English and back (${mode.name})', (
      tester,
    ) async {
      final answer = Completer<Uint8List>();
      h.system.english = () => answer.future;
      await open(tester, mode);
      await choose(tester, 'Translate');
      expect(h.system.translated, [same(onePixelPng)]);
      expect(find.byType(TranslatingBar), findsOneWidget);
      expect(await shown(tester), same(onePixelPng), reason: 'still readable');

      answer.complete(english);
      await h.settle(tester);
      expect(find.byType(TranslatingBar), findsNothing);
      expect(await shown(tester), same(english));

      await choose(tester, 'Original');
      expect(await shown(tester), same(onePixelPng));
      expect(h.system.translated, hasLength(1));
    });
  }

  testWidgets('the next page keeps its own picture', (tester) async {
    h.system.english = () async => english;
    await open(tester);
    await choose(tester, 'Translate');
    expect(await shown(tester), same(english));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await h.settle(tester);
    expect(await shown(tester), same(onePixelPng));
  });

  testWidgets('a refusal is one word, not an error', (tester) async {
    h.system.english = () async => throw TranslateRefusal.wordless;
    await open(tester);
    await choose(tester, 'Translate');
    expect(find.text('Wordless'), findsOneWidget);
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.backgroundColor, isNull);
    expect(find.byType(TranslatingBar), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a fault says why', (tester) async {
    h.system.english = () async => throw StateError('answered 500');
    await open(tester);
    await choose(tester, 'Translate');
    expect(find.textContaining('answered 500'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('leaving the reader drops the answer', (tester) async {
    final answer = Completer<Uint8List>();
    h.system.english = () => answer.future;
    await open(tester);
    await choose(tester, 'Translate');
    await tester.pumpWidget(const SizedBox());
    answer.complete(english);
    await tester.pump();
  });
}
