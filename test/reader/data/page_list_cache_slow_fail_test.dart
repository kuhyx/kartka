import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_list_cache.dart';

import '../support/fakes.dart';

/// A source whose page list fails after [takes] on the test's clock.
class _SlowSource extends FakeSource {
  new({required this.advance, this.takes = const Duration(seconds: 20)});

  final void Function(Duration) advance;
  Duration takes;
  Object? error = Exception('upstream: read timed out');

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    pageCalls.add(chapterUrl);
    advance(takes);
    if (error case final e?) throw e;
    return fakePages(chapterUrl, 2);
  }
}

/// reader.open waited 20 s on an upstream that timed out without naming a
/// WebView (971debc8): the next opens fail at once, for a while.
void main() {
  late MemoryKeyValueStore kv;
  late DateTime now;
  late PageListCache cache;
  late _SlowSource src;

  setUp(() {
    kv = MemoryKeyValueStore();
    now = DateTime.utc(2026, 12, 8, 12);
    cache = PageListCache(kv, now: () => now);
    src = _SlowSource(advance: (d) => now = now.add(d));
  });

  test('a 20 s failure fails the next open at once, on any chapter', () async {
    await expectLater(cache.pages(src, '/c/1'), throwsException);
    await expectLater(
      cache.pages(src, '/c/2'),
      throwsA(isA<SourceTimedOutBefore>()),
    );
    expect(src.pageCalls, ['/c/1']);
  });

  test('it also holds after a restart, and Retry asks anyway', () async {
    await expectLater(cache.pages(src, '/c/1'), throwsException);
    final restarted = PageListCache(kv, now: () => now);
    await expectLater(
      restarted.pages(src, '/c/1'),
      throwsA(isA<SourceKnownSlow>()),
    );
    src.error = null;
    expect(await restarted.pages(src, '/c/1', fresh: true), hasLength(2));
    expect(await restarted.pages(src, '/c/2'), hasLength(2));
    expect(await kv.entries(prefix: PageListCache.slowFailPrefix), isEmpty);
  });

  test('the mark lapses after an hour', () async {
    await expectLater(cache.pages(src, '/c/1'), throwsException);
    now = now.add(PageListCache.slowFailKeep + const Duration(seconds: 1));
    src.error = null;
    expect(await cache.pages(src, '/c/1'), hasLength(2));
  });

  test('a quick failure is not remembered', () async {
    src.takes = const Duration(seconds: 2);
    await expectLater(cache.pages(src, '/c/1'), throwsException);
    await expectLater(cache.pages(src, '/c/1'), throwsException);
    expect(src.pageCalls, hasLength(2));
  });

  group('a slow success', slowSuccessTests);

  test(
    'a slow background prefetch failure marks, so the open is at once',
    () async {
      expect(await cache.prefetch(src, '/c/1'), isTrue);
      await expectLater(
        cache.pages(src, '/c/1'),
        throwsA(isA<SourceTimedOutBefore>()),
      );
      expect(src.pageCalls, ['/c/1']);
    },
  );
}

/// reader.open waited 20 s on a source whose page list then came
/// (allmanga.to answered nothing and the extension served it, 971debc8).
void slowSuccessTests() {
  late MemoryKeyValueStore kv;
  late DateTime now;
  late PageListCache cache;
  late _SlowSource src;

  setUp(() {
    kv = MemoryKeyValueStore();
    now = DateTime.utc(2026, 12, 20, 12);
    cache = PageListCache(kv, now: () => now);
    src = _SlowSource(advance: (d) => now = now.add(d))..error = null;
  });

  test('a 20 s success marks the source as slow, for a week', () async {
    expect(await cache.knownSlow(src), isFalse);
    expect(await cache.pages(src, '/c/1'), hasLength(2));
    expect(await cache.knownSlow(src), isTrue);
    // It is no failure: the next chapters are still fetched.
    expect(await cache.pages(src, '/c/2'), hasLength(2));
    expect(src.pageCalls, ['/c/1', '/c/2']);
    now = now.add(PageListCache.slowOkKeep + const Duration(seconds: 1));
    expect(await cache.knownSlow(src), isFalse);
  });

  test('a quick fetch clears the mark', () async {
    await cache.pages(src, '/c/1');
    src.takes = const Duration(seconds: 1);
    await cache.pages(src, '/c/2');
    expect(await cache.knownSlow(src), isFalse);
  });

  test('a slow background prefetch marks it too', () async {
    expect(await cache.prefetch(src, '/c/1'), isTrue);
    expect(await cache.knownSlow(src), isTrue);
  });
}
