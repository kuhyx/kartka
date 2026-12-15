import 'dart:async';

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show WaitWatch;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/data/reader_settings.dart';
import 'package:kartka/reader/logic/reader_mode.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/ui/reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'reader_harness.dart';

/// The user-visible waits `reader.page` (28fffd0a) and `reader.chapter`
/// (19643be5) on a source paced like the phone's: the host serves an
/// image in 0.7 s and a page list in 0.6 s (MangaFire, Atsumaru), and the
/// extension's limiter holds every look-ahead call while a shown call is
/// out (`Pace.kt`). Each spinner is timed from mount to unmount, as
/// [WaitWatch] reports it: over 1 s is a perf.slow report.
void main() {
  const image = Duration(milliseconds: 700);
  const list = Duration(milliseconds: 600);
  const window = Duration(seconds: 1);
  late int shownOut;
  late Future<void> aheadTail;
  late Map<String, int> longest;
  final shown = <State, (String, int)>{};
  var now = 0;

  Future<T> paced<T>(Duration host, T Function() body) async {
    if (isAheadCall) {
      // The extension's rate limit: one look-ahead call starts per window
      // (a shown call waited 919 ms in it on the emulator).
      final slot = aheadTail;
      final next = Completer<void>();
      aheadTail = next.future;
      await slot;
      Future<void>.delayed(window, next.complete).ignore();
      while (shownOut > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(host);
      return body();
    }
    shownOut++;
    try {
      await Future<void>.delayed(host);
      return body();
    } finally {
      shownOut--;
    }
  }

  Future<void> open(WidgetTester tester) async {
    shownOut = 0;
    aheadTail = Future<void>.value();
    longest = {};
    shown.clear();
    now = 0;
    final prefs = ReaderPrefs(MemoryKeyValueStore());
    await prefs.setModeFor('fake|/m/1', ReaderMode.pagedLtr);
    await prefs.saveSettings(const ReaderSettings());
    final source = _PacedSource(paced, list);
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
            loadImage: (p) => paced(image, () => onePixelPng),
            precache: (_, _) async {},
          ),
        ),
      ),
    );
  }

  /// Pumps [ms] in 10 ms steps, timing each spinner's life.
  Future<void> run(WidgetTester tester, int ms) async {
    for (var t = 0; t < ms; t += 10) {
      await tester.pump(const Duration(milliseconds: 10));
      now += 10;
      final live = <State>{
        for (final e in find.byType(WaitWatch).evaluate())
          (e as StatefulElement).state,
      };
      for (final s in live) {
        shown.putIfAbsent(s, () => ((s.widget as WaitWatch).operation, now));
      }
      for (final s in shown.keys.where((s) => !live.contains(s)).toList()) {
        final (op, at) = shown.remove(s)!;
        final took = now - at;
        if (took > (longest[op] ?? 0)) longest[op] = took;
      }
    }
  }

  Future<void> turns(WidgetTester tester, int n, int everyMs) async {
    for (var i = 0; i < n; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await run(tester, everyMs);
    }
  }

  Future<void> report(WidgetTester tester, String name) async {
    // ignore: avoid_print -- the measured waits are the test's record
    print('$name: $longest');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('a cold open shows page 1 in under 1 s', (tester) async {
    await open(tester);
    await run(tester, 3000);
    await report(tester, 'cold open');
    expect(longest['reader.page'] ?? 0, lessThan(1000));
  });

  testWidgets('turning every 0.5 s keeps each page under 1 s (28fffd0a)', (
    tester,
  ) async {
    await open(tester);
    await run(tester, 2000);
    await turns(tester, 5, 500);
    await run(tester, 2000);
    await report(tester, 'turns 0.5 s');
    expect(longest['reader.page'] ?? 0, lessThan(1000));
  });

  testWidgets('reading into the next chapter every 0.5 s keeps the chapter '
      'and its pages under 1 s (19643be5)', (tester) async {
    await open(tester);
    await run(tester, 2000);
    // Pages 2-6, the trailing slot, then chapter 3's pages.
    await turns(tester, 9, 500);
    await run(tester, 2000);
    await report(tester, 'next chapter 0.5 s');
    expect(longest['reader.chapter'] ?? 0, lessThan(1000));
    expect(longest['reader.page'] ?? 0, lessThan(1000));
  });

  testWidgets('a jump to a page not fetched ahead is in under 1 s', (
    tester,
  ) async {
    await open(tester);
    await run(tester, 2000);
    final pager = tester.widget<PageView>(find.byType(PageView)).controller!;
    // Item 0 is the previous-chapter slot: item 6 is page 6.
    pager.jumpToPage(6);
    await run(tester, 2000);
    await report(tester, 'jump');
    expect(longest['reader.page'] ?? 0, lessThan(1000));
  });
}

/// Chapter 2 and 3 of six pages each, page lists paced like images.
class _PacedSource extends FakeSource {
  _PacedSource(this.paced, this.list)
    : super(
        chapterList: harnessChapters,
        pageMap: {'/c/2': fakePages('/c/2', 6), '/c/3': fakePages('/c/3', 6)},
      );

  final Future<T> Function<T>(Duration, T Function()) paced;
  final Duration list;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await paced(list, () => null);
    return super.pages(chapterUrl);
  }
}
