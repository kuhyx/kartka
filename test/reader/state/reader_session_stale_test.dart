import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/stale_chapter_error.dart';
import 'package:kartka/reader/state/reader_session.dart';

import '../support/fakes.dart';
import 'ahead_fixture.dart';
import 'session_fixture.dart';

/// What an extension throws for a chapter URL an older version stored.
class _Stale implements StaleChapterError {
  const new();
}

/// MangaFire after its API move (0f208fb6): chapter URLs are bare ids, an
/// old web path fails with "Refresh manga".
class _MovedSource extends FakeSource {
  new({super.chapterList, super.pageMap});

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    if (chapterUrl.startsWith('/')) throw const _Stale();
    return await super.pages(chapterUrl);
  }
}

const _old = '/title/abc-one/123-chapter-2-en';

const _fresh = [
  ChapterInfo(url: 'id3', name: 'Ch. 3', number: 3),
  ChapterInfo(url: 'id2', name: 'Ch. 2', number: 2),
  ChapterInfo(url: 'id1', name: 'Ch. 1', number: 1),
];

/// reader.open `Refresh manga` (0f208fb6, build 757): a MangaFire chapter
/// opened from a list stored before the extension's update failed. The
/// open now takes the chapter's new URL from the fresh list.
void main() {
  late SessionFixture f;
  setUp(() => f = SessionFixture());

  _MovedSource source() => _MovedSource(
    chapterList: _fresh,
    pageMap: {'id2': fakePages('id2', 4), 'id3': fakePages('id3', 2)},
  );

  test(
    'a stale chapter URL opens the same chapter from the fresh list',
    () async {
      final s = f.make(source: source(), chapter: _old);
      await s.open();
      expect(s.phase, ReaderPhase.ready);
      expect(s.error, isNull);
      expect(s.pages, hasLength(4));
      expect(s.pages.first.imageUrl, contains('id2'));
      await pumpEventQueue();
      expect(s.neighbours.next?.url, 'id3');
      expect([for (final g in s.segments) g.url], ['id2', 'id3']);
      final opens = [
        for (final e in await f.diagnostics.entries())
          if (e.kind == 'reader.open') e,
      ];
      expect(opens, isEmpty);
      s.dispose();
    },
  );

  test('the stored list names the number when the URL does not', () async {
    const opaque = '/title/abc-one/volume-x';
    final s = f.make(
      source: source(),
      chapter: opaque,
      stored: const StoredLists([
        ChapterInfo(url: opaque, name: 'Ch. 2', number: 2),
      ]),
    );
    await s.open();
    expect(s.phase, ReaderPhase.ready);
    expect(s.pages.first.imageUrl, contains('id2'));
    s.dispose();
  });

  test('a chapter the fresh list lacks fails with a reason', () async {
    final s = f.make(source: source(), chapter: '/title/abc-one/9-chapter-7');
    await s.open();
    expect(s.phase, ReaderPhase.failed);
    expect(s.error, contains('renamed its chapters'));
    s.dispose();
  });

  test('no number to match by fails with a reason', () async {
    final s = f.make(
      source: source(),
      chapter: '/title/abc-one/x',
      stored: const StoredLists(null),
    );
    await s.open();
    expect(s.phase, ReaderPhase.failed);
    s.dispose();
  });
}
