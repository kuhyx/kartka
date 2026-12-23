import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/state/reader_session.dart';

import '../../support/fake_stand_in.dart';
import '../support/fakes.dart';
import 'session_fixture.dart';

/// Lists its chapters, but blocks this device on every page list.
class _Blocks extends FakeSource {
  new() : super(chapterList: sessionChapters);

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    pageCalls.add(chapterUrl);
    throw const FakeBlock();
  }
}

/// A chapter whose source blocks this device is read from another one
/// (bcf6a474).
void main() {
  late SessionFixture f;
  late FakeSource other;
  late FakeStandIns standIns;

  setUp(() {
    f = SessionFixture();
    other = FakeSource(
      id: 'other',
      pageMap: {'/c/2': fakePages('/c/2', 4), '/c/3': fakePages('/c/3', 2)},
    );
    standIns = FakeStandIns(other)
      ..onSearch = () => f.clock = f.clock.add(const Duration(seconds: 4));
  });

  Future<List<String>> kinds() async => [
    for (final e in await f.diagnostics.entries()) e.kind,
  ];

  test('it opens, the slow search is not reported, and reads on', () async {
    final s = f.make(
      source: _Blocks(),
      standIns: standIns,
      pageLists: PageListCache(MemoryKeyValueStore()),
    );
    var told = false;
    s.addListener(() => told |= s.slowSource && s.phase == ReaderPhase.loading);
    await s.open();
    expect(s.phase, ReaderPhase.ready);
    expect(s.pages, hasLength(4));
    expect(told, isTrue, reason: 'the wait is a known one while it lasts');
    await s.image(0);
    await pumpEventQueue();
    expect(await kinds(), isNot(contains('reader.open')));

    s.onItem(3);
    await pumpEventQueue();
    expect(other.pageCalls, ['/c/2', '/c/3']);
  });

  test('pages of another part come with a note', () async {
    final s = f.make(source: _Blocks(), standIns: standIns..note = 'part 2');
    expect(s.note, isNull);
    await s.open();
    await pumpEventQueue();
    expect(s.note, 'part 2');
  });

  test('Retry asks the source itself again', () async {
    await f.make(source: _Blocks(), standIns: standIns, fresh: true).open();
    expect(standIns.freshCalls.first, isTrue);
  });

  test('with no other source the block is the error shown', () async {
    standIns.other = null;
    final s = f.make(source: _Blocks(), standIns: standIns);
    await s.open();
    expect(s.phase, ReaderPhase.failed);
    expect('${s.error}', contains('blocks this network'));
  });

  test('a reader closed during the search is left alone', () async {
    final s = f.make(source: _Blocks(), standIns: standIns);
    standIns.onSearch = null;
    final opened = s.open();
    s.dispose();
    await opened;
    expect(s.slowSource, isFalse);
  });

  group('a source whose images are refused', () {
    final spare = FakeSource(
      id: 'other',
      pageMap: {
        for (final (c, n) in [('/c/2', 3), ('/c/3', 2)])
          c: [
            for (var i = 0; i < n; i++)
              PageRef(index: i, imageUrl: 'https://spare.test$c/$i.png'),
          ],
      },
    );
    late FakeSource own;

    setUp(() {
      f.refused = 'https://img.test';
      own = FakeSource(
        chapterList: sessionChapters,
        pageMap: {'/c/2': fakePages('/c/2', 5), '/c/3': fakePages('/c/3', 5)},
      );
    });

    int lists() => own.pageCalls.where((c) => c == '/c/2').length;

    test('is left for another one, at the page being read', () async {
      final s = f.make(source: own, standIns: FakeStandIns(spare));
      final phases = <ReaderPhase>[];
      s.addListener(() => phases.add(s.phase));
      await s.open();
      s.onItem(s.strip.itemForPage(1));
      await expectLater(s.image(1), throwsA(isA<FakeBlock>()));
      await pumpEventQueue();
      expect(phases, contains(ReaderPhase.loading));
      expect(s.phase, ReaderPhase.ready);
      expect((s.pages.length, s.page), (3, 1));
      expect(await s.image(1), hasLength(1));

      s.onItem(s.strip.itemForPage(2));
      await pumpEventQueue();
      expect(s.segments, hasLength(2));
      expect(s.segments.last.pages.first.imageUrl, contains('spare.test'));
    });

    test('a shorter chapter shows its last page and is not read', () async {
      final s = f.make(source: own, standIns: FakeStandIns(spare));
      await s.open();
      s.onItem(s.strip.itemForPage(3));
      await s.image(3).then<void>((_) {}, onError: (Object _) {});
      await pumpEventQueue();
      expect((s.pages.length, s.page), (3, 2));
      s.onItem(s.strip.itemForPage(2));
      await pumpEventQueue();
      expect(f.progress.markedRead, isEmpty);
    });

    test('with no other one each page keeps its error, asked once', () async {
      final s = f.make(source: own, standIns: FakeStandIns());
      await s.open();
      for (var i = 0; i < 3; i++) {
        await expectLater(s.image(0), throwsA(isA<FakeBlock>()));
        await pumpEventQueue();
      }
      expect((s.phase, s.pages.length), (ReaderPhase.ready, 5));
      expect(lists(), 2, reason: 'the open and one search');
    });

    test("any other failure stays the page's own", () async {
      f
        ..refused = null
        ..imageError = StateError('broken');
      final s = f.make(source: own, standIns: FakeStandIns(spare));
      await s.open();
      await expectLater(s.image(0), throwsStateError);
      await pumpEventQueue();
      expect((s.pages.length, lists()), (5, 1));
    });
  });
}
