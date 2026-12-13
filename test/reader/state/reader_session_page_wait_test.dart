import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/reader/data/reader_settings.dart';
import 'package:kartka/reader/logic/shown_page_wait.dart';

import '../support/fakes.dart';

import 'session_fixture.dart';

/// The page-wait probe (28fffd0a): a shown page that spun 1 s or more is
/// logged as `reader.pagewait`, naming the step and the image host.
void main() {
  late SessionFixture f;
  setUp(() => f = SessionFixture());

  Future<List<String>> probes() async => [
    for (final e in await f.diagnostics.entries())
      if (e.kind == 'reader.pagewait') e.error,
  ];

  test('a shown page held 1.5 s names its fetch and host', () async {
    final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final s = f.make();
    await s.open();
    s.image(0).ignore();
    f.clock = f.clock.add(const Duration(milliseconds: 1500));
    gate.complete();
    await pumpEventQueue();
    expect(await probes(), [
      contains('ReaderProbe: fake page waited on open from img.test'),
    ]);
  });

  test('a page already in is not timed; a quick one is not logged', () async {
    final s = f.make();
    await s.open();
    await s.image(0);
    f.clock = f.clock.add(const Duration(seconds: 3));
    await s.image(0);
    s.image(1).ignore();
    await pumpEventQueue();
    expect(await probes(), isEmpty);
  });

  test('an off-screen neighbour that spins is not timed', () async {
    final gate = f.imageGates['https://img.test/c/2/2.png'] = Completer();
    final s = f.make();
    await s.open();
    s.image(2).ignore();
    f.clock = f.clock.add(const Duration(seconds: 3));
    gate.complete();
    await pumpEventQueue();
    expect(await probes(), isEmpty);
  });

  Future<void> wait2s(Completer<void> gate) async {
    f.clock = f.clock.add(const Duration(seconds: 2));
    gate.complete();
    await pumpEventQueue();
  }

  test(
    'an open that began with covers on the limiter is not reported',
    () async {
      final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
      final s = f.make(shownPages: ShownPageWait(sharedLimit: () => true));
      await s.open();
      s.image(0).ignore();
      await wait2s(gate);
      expect(await probes(), isEmpty);
    },
  );

  test('an open with no covers on the limiter still names open', () async {
    final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final s = f.make(shownPages: ShownPageWait(sharedLimit: () => false));
    await s.open();
    s.image(0).ignore();
    await wait2s(gate);
    expect(await probes(), [contains('waited on open from img.test')]);
  });

  test('a turn past the look-aheads names turn', () async {
    await f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 1));
    final gate = f.imageGates['https://img.test/c/2/4.png'] = Completer();
    final s = f.make();
    await s.open();
    await s.image(0);
    await pumpEventQueue(); // The look-ahead lands.
    s
      ..onItem(s.strip.itemForPage(4))
      ..image(4).ignore();
    await wait2s(gate);
    expect(await probes(), [contains('waited on turn from img.test')]);
  });

  test(
    'a turn made with a look-ahead still out on the host is quiet',
    () async {
      await f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 1));
      final out = f.imageGates['https://img.test/c/2/1.png'] = Completer();
      final gate = f.imageGates['https://img.test/c/2/4.png'] = Completer();
      final s = f.make();
      await s.open();
      await s.image(0);
      await pumpEventQueue();
      // Page 1's look-ahead is out when the reader jumps to page 4.
      s
        ..onItem(s.strip.itemForPage(4))
        ..image(4).ignore();
      await wait2s(gate);
      out.complete();
      await pumpEventQueue();
      expect(await probes(), isEmpty);
    },
  );

  test('reading page by page through the look-aheads logs no wait', () async {
    final s = f.make();
    await s.open();
    await s.image(0);
    await pumpEventQueue();
    for (var p = 1; p <= 3; p++) {
      f.clock = f.clock.add(const Duration(seconds: 3));
      s.onItem(s.strip.itemForPage(p));
      await s.image(p);
      await pumpEventQueue();
    }
    final all = await probes();
    expect(all, isEmpty);
    expect(all.where((e) => e.contains('after turn')), isEmpty);
  });

  test('the first page past a chapter edge names advance', () async {
    await f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 0));
    final gate = f.imageGates['https://img.test/c/3/0.png'] = Completer();
    final s = f.make(source: _threeChapters());
    await s.open();
    await s.image(0);
    s.onItem(s.strip.itemForPage(4));
    await pumpEventQueue();
    expect(s.segments, hasLength(2));
    s
      ..onItem(s.strip.itemForPage(0, segment: 1))
      ..image(5).ignore();
    await wait2s(gate);
    expect(await probes(), [contains('waited on advance from img.test')]);
  });

  test('a loaded next chapter has its first page fetched ahead', () async {
    final s = f.make(source: _threeChapters());
    await s.open();
    await s.image(0);
    // Page 2 of 5: the look-ahead window stops short of the next chapter.
    s.onItem(s.strip.itemForPage(1));
    await pumpEventQueue();
    expect(s.segments, hasLength(2));
    expect(f.fetched, contains('https://img.test/c/3/0.png'));
    // Its fetch began long before the swipe: no wait to name `advance`.
    f.clock = f.clock.add(const Duration(seconds: 3));
    s.onItem(s.strip.itemForPage(0, segment: 1));
    await s.image(5);
    await pumpEventQueue();
    expect(await probes(), isEmpty);
  });

  test('look-ahead off: the next chapter page is not fetched early', () async {
    await f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 0));
    final s = f.make(source: _threeChapters());
    await s.open();
    await s.image(0);
    s.onItem(s.strip.itemForPage(4));
    await pumpEventQueue();
    expect(f.fetched, isNot(contains('https://img.test/c/3/0.png')));
  });

  test(
    'a look-ahead page reached while it waits is fetched as shown',
    () async {
      // The source's limiter holds look-ahead calls behind shown ones.
      final held = f.aheadGate = Completer();
      final s = f.make();
      await s.open();
      await s.image(0);
      await pumpEventQueue();
      const page1 = 'https://img.test/c/2/1.png';
      expect(f.fetchedAhead, contains(page1));
      final before = f.fetched.where((u) => u == page1).length;
      f.clock = f.clock.add(const Duration(seconds: 2));
      s.onItem(s.strip.itemForPage(1));
      final bytes = s.image(1);
      await pumpEventQueue();
      expect(f.fetched.where((u) => u == page1), hasLength(before));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // Sent again as the shown page's: it arrives with the look-ahead held.
      expect(f.fetched.where((u) => u == page1), hasLength(before + 1));
      expect(f.fetchedAhead.where((u) => u == page1), hasLength(before));
      expect(await bytes, isNotEmpty);
      held.complete();
    },
  );

  test('joining a page the details screen warmed names warm', () async {
    final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final began = f.clock.subtract(const Duration(milliseconds: 50));
    final s = f.make(imageStarted: (_) => (at: began, warm: true));
    await s.open();
    s.image(0).ignore();
    await wait2s(gate);
    expect(await probes(), [contains('waited on warm from img.test')]);
  });

  test(
    'a warm joined by an open with covers on the limiter is quiet',
    () async {
      final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
      final began = f.clock.subtract(const Duration(milliseconds: 50));
      final s = f.make(
        imageStarted: (_) => (at: began, warm: true),
        shownPages: ShownPageWait(sharedLimit: () => true),
      );
      await s.open();
      s.image(0).ignore();
      await wait2s(gate);
      expect(await probes(), isEmpty);
    },
  );

  test(
    'a shown page that failed is fetched again ahead of the look-aheads',
    () async {
      f.failOnce.add('https://img.test/c/2/0.png');
      final gate = f.imageGates['https://img.test/c/2/1.png'] = Completer();
      final s = f.make();
      await s.open();
      await pumpEventQueue();
      // Page 0 failed; page 1's look-ahead is out. The retry must not wait
      // for it (reader.pagewait `queue`, 4991bfc8).
      final retried = s.image(0);
      f.clock = f.clock.add(const Duration(seconds: 2));
      await retried.timeout(const Duration(seconds: 1));
      gate.complete();
      await pumpEventQueue();
      expect(await probes(), [isNot(contains('waited on queue'))]);
    },
  );

  test('the shown page holds the gate until it arrives', () async {
    final gate = f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final shown = ShownPageWait();
    final s = f.make(shownPages: shown);
    await s.open();
    s.image(0).ignore();
    expect(shown.busy, isTrue);
    gate.complete();
    await pumpEventQueue();
    expect(shown.busy, isFalse);
  });

  test('leaving the reader releases its shown page', () async {
    f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final shown = ShownPageWait();
    final s = f.make(shownPages: shown);
    await s.open();
    expect(shown.busy, isTrue);
    s.dispose();
    expect(shown.busy, isFalse);
  });

  test('the open holds the gate before its page list arrives', () async {
    final source = _LatePages();
    final shown = ShownPageWait();
    final s = f.make(source: source, shownPages: shown);
    final opened = s.open();
    await pumpEventQueue();
    expect(shown.busy, isTrue);
    source.pagesIn.complete(fakePages('/c/2', 5));
    await opened;
    await pumpEventQueue();
    expect(shown.busy, isFalse);
  });

  test('the open holds the gate until its first 3 pages are in', () async {
    final third = f.imageGates['https://img.test/c/2/2.png'] = Completer();
    final shown = ShownPageWait();
    final s = f.make(shownPages: shown);
    await s.open();
    await pumpEventQueue();
    expect(shown.busy, isTrue);
    third.complete();
    await pumpEventQueue();
    expect(shown.busy, isFalse);
  });

  test('an open that fails releases its hold', () async {
    final source = _LatePages();
    final shown = ShownPageWait();
    final s = f.make(source: source, shownPages: shown);
    final opened = s.open();
    await pumpEventQueue();
    source.pagesIn.completeError(StateError('offline'));
    await opened;
    expect(shown.busy, isFalse);
  });

  test('the next chapter waits for the shown page, at most maxHold', () {
    fakeAsync((async) {
      f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 0)).ignore();
      final gate = f.imageGates['https://img.test/c/2/2.png'] = Completer();
      final source = _LateList();
      final s = f.make(source: source, shownPages: ShownPageWait());
      s.open().ignore();
      async.flushMicrotasks();
      s
        ..onItem(s.strip.itemForPage(2))
        ..image(2).ignore();
      source.list.complete(sessionChapters);
      async.flushMicrotasks();
      expect(source.pageCalls, ['/c/2']);
      gate.complete();
      async.flushMicrotasks();
      expect(source.pageCalls, ['/c/2', '/c/3']);
    });
  });

  test('a stuck shown page holds the next chapter 3 s at most', () {
    fakeAsync((async) {
      f.imageGates['https://img.test/c/2/2.png'] = Completer();
      final source = _LateList();
      // The gate reads the fake clock: on the real one every idle() call
      // got a fresh 3 s in fake time.
      final t0 = DateTime.utc(2026, 11, 27);
      final gate = ShownPageWait(now: () => t0.add(async.elapsed));
      final s = f.make(source: source, shownPages: gate);
      s.open().ignore();
      async.flushMicrotasks();
      s.onItem(s.strip.itemForPage(2));
      source.list.complete(sessionChapters);
      async.elapse(const Duration(milliseconds: 2900));
      expect(source.pageCalls, ['/c/2']);
      async.elapse(const Duration(milliseconds: 100));
      expect(source.pageCalls, ['/c/2', '/c/3']);
    });
  });

  test(
    'a burst of turns after a pause finds the default window loaded',
    () async {
      final src = FakeSource(
        chapterList: sessionChapters,
        pageMap: {'/c/2': fakePages('/c/2', 12)},
      );
      final s = f.make(source: src);
      await s.open();
      await s.image(0);
      await pumpEventQueue(); // The reader reads; the host fills the window.
      await pumpEventQueue();
      for (var p = 1; p <= 6; p++) {
        expect(
          s.loadedImage(p),
          isNotNull,
          reason: 'page $p was fetched ahead',
        );
      }
      expect(s.loadedImage(7), isNull);
    },
  );
}

/// A source whose chapter list arrives when [list] completes.
class _LateList extends FakeSource {
  new()
    : super(
        chapterList: sessionChapters,
        pageMap: {'/c/2': fakePages('/c/2', 5), '/c/3': fakePages('/c/3', 3)},
      );

  final list = Completer<List<ChapterInfo>>();

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) => list.future;
}

/// A source whose page list arrives when [pagesIn] completes.
class _LatePages extends FakeSource {
  new() : super(chapterList: sessionChapters, pageMap: const {});

  final pagesIn = Completer<List<PageRef>>();

  @override
  Future<List<PageRef>> pages(String chapterUrl) => pagesIn.future;
}

FakeSource _threeChapters() => FakeSource(
  chapterList: sessionChapters,
  pageMap: {'/c/2': fakePages('/c/2', 5), '/c/3': fakePages('/c/3', 3)},
);
