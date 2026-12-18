import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/data/reader_settings.dart';

import '../support/fakes.dart';

import 'session_fixture.dart';

/// A page reached while its look-ahead is still out is fetched again as the
/// shown page, at once and one such call at a time (reader.pagewait
/// `waited on prefetch`, 202997cb).
void main() {
  late SessionFixture f;
  setUp(() => f = SessionFixture());

  Future<List<String>> probes() async => [
    for (final e in await f.diagnostics.entries())
      if (e.kind == 'reader.pagewait') e.error,
  ];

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
      // Sent again as the shown page's at once (202997cb): it arrives with
      // the look-ahead held.
      expect(f.fetched.where((u) => u == page1), hasLength(before + 1));
      expect(f.fetchedAhead.where((u) => u == page1), hasLength(before));
      expect(await bytes, isNotEmpty);
      held.complete();
    },
  );

  test('a page reached while its look-ahead waits on a 0.7 s host is in '
      'under 1 s (202997cb)', () async {
    // The look-ahead sits in the source's limiter; the host then serves the
    // shown call in 700 ms (a MangaFire image costs 0.5-0.9 s).
    final held = f.aheadGate = Completer();
    final s = f.make();
    await s.open();
    await s.image(0);
    await pumpEventQueue();
    const page1 = 'https://img.test/c/2/1.png';
    final before = f.fetched.where((u) => u == page1).length;
    f.clock = f.clock.add(const Duration(seconds: 2));
    final asked = f.clock;
    final host = f.imageGates[page1] = Completer();
    final watch = Stopwatch()..start();
    s.onItem(s.strip.itemForPage(1));
    final bytes = s.image(1);
    while (f.fetched.where((u) => u == page1).length == before) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    f.clock = asked.add(watch.elapsed + const Duration(milliseconds: 700));
    host.complete();
    expect(await bytes, isNotEmpty);
    await pumpEventQueue();
    expect(await probes(), isEmpty);
    held.complete();
  });

  test('a page reached while two passed pages are still out is sent as '
      'shown at once and is in under 1 s (202997cb)', () async {
    final held = f.aheadGate = Completer();
    final s = f.make();
    await s.open();
    await s.image(0);
    await pumpEventQueue();
    String url(int i) => 'https://img.test/c/2/$i.png';
    expect(f.fetchedAhead, containsAll([url(1), url(2), url(3)]));
    int sent(int i) => f.fetched.where((x) => x == url(i)).length;
    final before = [for (var i = 0; i < 4; i++) sent(i)];
    // Turns faster than the host serves: pages 1 and 2 stay out.
    final host1 = f.imageGates[url(1)] = Completer();
    final host2 = f.imageGates[url(2)] = Completer();
    for (final i in [1, 2]) {
      s.onItem(s.strip.itemForPage(i));
      s.image(i).ignore();
      await pumpEventQueue();
      expect(sent(i), before[i] + 1);
    }
    f.clock = f.clock.add(const Duration(seconds: 2));
    final asked = f.clock;
    final host3 = f.imageGates[url(3)] = Completer();
    s.onItem(s.strip.itemForPage(3));
    final bytes3 = s.image(3);
    await pumpEventQueue();
    // Page 3 never waits for page 1 or 2 to land, nor on its look-ahead.
    expect(sent(3), before[3] + 1);
    f.clock = asked.add(const Duration(milliseconds: 700));
    host3.complete();
    expect(await bytes3, isNotEmpty);
    await pumpEventQueue();
    expect(await probes(), isEmpty);
    host1.complete();
    host2.complete();
    held.complete();
  });

  test('the first page of the next chapter reached while its look-ahead waits '
      'on a 0.7 s host is in under 1 s (19643be5)', () async {
    // One page ahead: the next chapter's first page is out beside it.
    await f.prefs.saveSettings(const ReaderSettings(prefetchAhead: 1));
    final held = f.aheadGate = Completer();
    final s = f.make(source: _threeChapters());
    await s.open();
    await s.image(0);
    // Page 2 of 5: the next chapter loads and its first page goes ahead.
    s.onItem(s.strip.itemForPage(1));
    await s.image(1);
    await pumpEventQueue();
    const first = 'https://img.test/c/3/0.png';
    expect(s.segments, hasLength(2));
    expect(f.fetchedAhead, contains(first));
    final before = f.fetched.where((u) => u == first).length;
    f.clock = f.clock.add(const Duration(seconds: 2));
    final asked = f.clock;
    final host = f.imageGates[first] = Completer();
    final watch = Stopwatch()..start();
    s.onItem(s.strip.itemForPage(0, segment: 1));
    final bytes = s.image(5);
    while (f.fetched.where((u) => u == first).length == before) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    f.clock = asked.add(watch.elapsed + const Duration(milliseconds: 700));
    host.complete();
    expect(await bytes, isNotEmpty);
    await pumpEventQueue();
    expect(await probes(), isEmpty);
    held.complete();
  });
}

FakeSource _threeChapters() => FakeSource(
  chapterList: sessionChapters,
  pageMap: {'/c/2': fakePages('/c/2', 5), '/c/3': fakePages('/c/3', 3)},
);
