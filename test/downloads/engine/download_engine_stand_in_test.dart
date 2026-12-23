import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/downloads/engine/download_engine.dart';
import 'package:kartka/downloads/engine/retry.dart';
import 'package:kartka/downloads/keys.dart';
import 'package:kartka/downloads/queue/download_task.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/platform/platform.dart';

import '../../support/fake_stand_in.dart';
import '../fakes.dart';

class _Own extends FakeSource {
  new() : super(pages: _pages('own', 3));

  bool blocks = true;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    pageCalls++;
    if (blocks) throw const FakeBlock();
    return pageList;
  }
}

List<PageRef> _pages(String host, int count) => [
  for (var i = 0; i < count; i++)
    PageRef(index: i, imageUrl: 'https://$host.test/$i.png'),
];

/// A chapter whose source blocks this device is downloaded from another one
/// (bcf6a474).
void main() {
  const key = 'mangadex|/title/1';
  const url = '/chapter/9';
  final task = DownloadTask(
    mangaKey: key,
    chapter: const ChapterInfo(url: url, name: 'Ch. 9'),
    enqueuedAt: DateTime.utc(2026),
  );
  late MemoryBlobStore blobs;
  late _Own own;
  late FakeStandIns standIns;

  DownloadEngine engine(FakeLoader loader) => DownloadEngine(
    blobs: blobs,
    loadPage: loader.call,
    sourceFor: (_) async => own,
    policy: const RetryPolicy(maxAttempts: 3),
    sleep: (_) async {},
    standIns: () => standIns,
  );

  Future<List<Object?>> stored(int count) async => [
    for (var i = 0; i < count; i++) await blobs.get(pageBlobKey(key, url, i)),
  ];

  setUp(() {
    blobs = MemoryBlobStore();
    own = _Own();
    standIns = FakeStandIns(FakeSource(id: 'b', pages: _pages('other', 2)));
  });

  test('a blocked chapter is stored from another source', () async {
    final loader = FakeLoader();
    final done = await engine(loader).download(task, onProgress: (_) {});
    expect(done.pageCount, 2);
    expect(await stored(2), [
      fakeImage('https://other.test/0.png'),
      fakeImage('https://other.test/1.png'),
    ]);
  });

  test('pages of two sources never mix in one chapter', () async {
    // The own source stored page 0, then began to block.
    await blobs.put(pageBlobKey(key, url, 0), fakeImage('own page'));
    await expectLater(
      engine(
        FakeLoader(
          failures: 9,
          error: KartkaHttpException(Uri.parse('https://x'), 404),
        ),
      ).download(task, onProgress: (_) {}),
      throwsA(isA<KartkaHttpException>()),
    );
    expect(await stored(1), [null]);

    // The other source stored page 0, then the own one answers again.
    await blobs.put(pageBlobKey(key, url, 0), fakeImage('other page'));
    own.blocks = false;
    final done = await engine(FakeLoader()).download(task, onProgress: (_) {});
    expect(done.pageCount, 3);
    expect((await stored(1)).single, fakeImage('https://own.test/0.png'));

    // Its own pages are kept again from then on.
    final again = FakeLoader();
    await engine(again).download(task, onProgress: (_) {});
    expect(again.calls, isEmpty);
  });

  test('a source whose images are refused is left by the next run', () async {
    own.blocks = false;
    final loader = FakeLoader(failures: 1, error: const FakeBlock());
    await expectLater(
      engine(loader).download(task, onProgress: (_) {}),
      throwsA(isA<FakeBlock>()),
    );
    await engine(FakeLoader()).download(task, onProgress: (_) {});
    expect(await stored(2), [
      fakeImage('https://other.test/0.png'),
      fakeImage('https://other.test/1.png'),
    ]);
  });

  test('a block nobody stands in for fails at once', () async {
    standIns.other = null;
    await expectLater(
      engine(FakeLoader()).download(task, onProgress: (_) {}),
      throwsA(isA<FakeBlock>()),
    );
    expect(own.pageCalls, 1, reason: 'asking again gets the same');
  });
}
