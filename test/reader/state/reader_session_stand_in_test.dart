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
}
