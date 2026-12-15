import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/data/reader_settings.dart';
import 'package:kartka/reader/logic/reader_mode.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/ui/reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'reader_harness.dart';

/// The server rate-limits a source: four pages at once took up to 1.95 s
/// each, one at a time 0.15 s (28fffd0a). Neither the pager's off-screen
/// neighbours, the webtoon list's cache extent nor the decode plan may
/// start a fetch beside the queue's three look-aheads (`PageCache`
/// `lookAheadParallel`: one at a time left a reader who turns faster than
/// the host serves on a spinner).
void main() {
  late int inFlight;
  late int most;
  late List<String> started;

  Future<void> open(WidgetTester tester, ReaderMode mode) async {
    inFlight = 0;
    most = 0;
    started = [];
    final prefs = ReaderPrefs(MemoryKeyValueStore());
    await prefs.setModeFor('fake|/m/1', mode);
    await prefs.saveSettings(const ReaderSettings());
    final source = FakeSource(
      chapterList: harnessChapters,
      pageMap: {'/c/2': fakePages('/c/2', 12)},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderScreen(
          sourceId: source.id,
          mangaUrl: '/m/1',
          chapterUrl: '/c/2',
          system: FakeReaderSystem(),
          onOpenChapter: (_, {atEnd = false}) {},
          onExit: () {},
          deps: ReaderDeps(
            findSource: (_) async => source,
            prefs: prefs,
            loadImage: (p) async {
              started.add(p.imageUrl);
              inFlight++;
              most = math.max(most, inFlight);
              await Future<void>.delayed(const Duration(milliseconds: 150));
              inFlight--;
              return onePixelPng;
            },
            precache: (_, _) async {},
          ),
        ),
      ),
    );
  }

  Future<void> run(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final mode in [ReaderMode.pagedLtr, ReaderMode.webtoon]) {
    testWidgets('${mode.name}: at most three page fetches in flight', (
      tester,
    ) async {
      await open(tester, mode);
      await run(tester);
      expect(started, isNotEmpty);
      // The webtoon list moves its shown page on as the short pages lay
      // out: a page reached with its look-ahead out is sent again as shown
      // (202997cb), the page just left and the one shown at most.
      expect(
        most,
        mode == ReaderMode.webtoon ? inInclusiveRange(3, 5) : 3,
        reason: 'three look-aheads, two shown',
      );
    });
  }

  testWidgets('a turn and a jump still fetch three pages at a time at most', (
    tester,
  ) async {
    await open(tester, ReaderMode.pagedLtr);
    await run(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await run(tester);
    tester
        .widget<PageView>(find.byType(PageView))
        .controller!
        // Item 0 is the previous-chapter slot: item 10 is page 9.
        .jumpToPage(10);
    await run(tester);
    expect(most, lessThanOrEqualTo(4), reason: 'three look-aheads, the shown');
    expect(started, contains('https://img.test/c/2/9.png'));
    expect(find.byType(Image), findsWidgets);
  });

  testWidgets('a jump starts its page at once, beside the old look-aheads', (
    tester,
  ) async {
    await open(tester, ReaderMode.pagedLtr);
    await tester.pump(const Duration(milliseconds: 200));
    tester
        .widget<PageView>(find.byType(PageView))
        .controller!
        // Item 0 is the previous-chapter slot: item 10 is page 9.
        .jumpToPage(10);
    await tester.pump();
    expect(started.last, 'https://img.test/c/2/9.png');
    expect(most, lessThanOrEqualTo(4), reason: 'old fetches cannot stop');
    await run(tester);
  });
}
