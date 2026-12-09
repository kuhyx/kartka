import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/background_paced.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/page_warm_slot.dart';

import '../support/fakes.dart';

ReadingProgress _at(String chapterUrl, {int page = 0}) => ReadingProgress(
  key: mangaKeyOf('fake', '/m/1'),
  chapterUrl: chapterUrl,
  chapterNumber: 2,
  page: page,
  readAt: DateTime.utc(2026, 11, 19),
);

/// A source with a declared limiter that records which calls ran as
/// background work and can answer one as the host cancelling it.
class _PacedSource extends FakeSource implements BackgroundPaced {
  new({super.pageMap, this.cancelAt, this.cancels = 1 << 30});

  final String? cancelAt;

  /// How many calls to [cancelAt] are cancelled before one succeeds.
  int cancels;
  final List<bool> background = [];

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    background.add(isBackgroundCall);
    if (chapterUrl == cancelAt && cancels-- > 0) {
      pageCalls.add(chapterUrl);
      throw const ExtensionCallCancelled();
    }
    return await super.pages(chapterUrl);
  }
}

/// A paced source whose page lists wait for [hold].
class _BlockedSource extends _PacedSource {
  new(this.hold, Map<String, List<PageRef>> map) : super(pageMap: map);

  final Future<void> hold;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await hold;
    return await super.pages(chapterUrl);
  }
}

/// Once the details screen has loaded, the Continue chapter's page list is
/// fetched ahead, so its reader opens from the cache (971debc8).
void main() {
  late PageListCache cache;
  late FakeSource src;
  late List<String> images;

  setUp(() {
    images = [];
    cache = PageListCache(MemoryKeyValueStore());
    src = FakeSource(
      pageMap: {'/c/1': fakePages('/c/1', 3), '/c/2': fakePages('/c/2', 4)},
    );
  });

  PageWarmSlot slot({ReadingProgress? saved, FakeDownloads? downloads}) =>
      PageWarmSlot(
        cache: cache,
        findSource: (id) async => id == src.id ? src : null,
        progress: () => FakeProgress(initial: saved),
        downloads: () => downloads,
        images: PageImageWarmer((p) async {
          images.add(p.imageUrl);
          return Uint8List(1);
        }, count: 2),
      );

  test('the Continue chapter is fetched once details loaded', () async {
    final s = slot(saved: _at('/c/2'))..opened(mangaKeyOf('fake', '/m/1'));
    expect(src.pageCalls, isEmpty, reason: 'not beside the details fetch');
    s.loaded(mangaKeyOf('fake', '/m/1'));
    await pumpEventQueue();
    expect(src.pageCalls, ['/c/2']);
    expect(await cache.pages(src, '/c/2'), hasLength(4));
    expect(src.pageCalls, ['/c/2']);
  });

  test('nothing is fetched without progress, a source, or when the chapter '
      'is downloaded', () async {
    slot().loaded(mangaKeyOf('fake', '/m/1'));
    slot(saved: _at('/c/2')).loaded(mangaKeyOf('gone', '/m/1'));
    slot(
      saved: _at('/c/2'),
      downloads: FakeDownloads({'/c/2': fakePages('/c/2', 1)}),
    ).loaded(mangaKeyOf('fake', '/m/1'));
    await pumpEventQueue();
    expect(src.pageCalls, isEmpty);
  });

  test('a failing warm-up is swallowed', () async {
    slot(saved: _at('/c/404')).loaded(mangaKeyOf('fake', '/m/1'));
    await pumpEventQueue();
    expect(src.pageCalls, ['/c/404']);
  });

  test('with no progress, the first unread chapter is fetched', () async {
    slot().loaded(mangaKeyOf('fake', '/m/1'), firstUnread: '/c/1');
    await pumpEventQueue();
    expect(src.pageCalls, ['/c/1']);
  });

  test('the first images are warmed from the saved page (28fffd0a)', () async {
    slot(saved: _at('/c/2', page: 1)).loaded(mangaKeyOf('fake', '/m/1'));
    await pumpEventQueue();
    expect(images, [
      'https://img.test/c/2/1.png',
      'https://img.test/c/2/2.png',
    ]);
    slot().loaded(mangaKeyOf('fake', '/m/1'), firstUnread: '/c/1');
    await pumpEventQueue();
    expect(images.last, 'https://img.test/c/1/1.png');
    expect(images[2], 'https://img.test/c/1/0.png');
  });

  test('progress wins over the first unread chapter', () async {
    slot(saved: _at('/c/2'))
        .loaded(mangaKeyOf('fake', '/m/1'), firstUnread: '/c/1');
    await pumpEventQueue();
    expect(src.pageCalls, ['/c/2']);
  });

  testWidgets('it shows nothing in the menu', (tester) async {
    final w = slot().build(
      tester.element(find.byType(View)),
      mangaKeyOf('fake', '/m/1'),
      const MangaDetails(sourceId: 'fake', url: '/m/1', title: 'M'),
    );
    expect(w, isA<SizedBox>());
  });

  test('warmChapter warms any chapter from its first page (Updates)', () async {
    final s = slot(saved: _at('/c/2', page: 3))
      ..warmChapter(mangaKeyOf('fake', '/m/1'), '/c/1');
    await pumpEventQueue();
    expect(src.pageCalls, ['/c/1']);
    expect(images, [
      'https://img.test/c/1/0.png',
      'https://img.test/c/1/1.png',
    ], reason: 'from page 1, not the saved page');
    s.warmChapter(mangaKeyOf('fake', '/m/1'), '/c/404');
    await pumpEventQueue();
    expect(src.pageCalls.last, '/c/404', reason: 'a failure is swallowed');
  });

  group('the unread rows on screen (rate-limited sources)', () {
    final key = mangaKeyOf('fake', '/m/1');
    late _PacedSource paced;

    PageWarmSlot slotFor(MangaSource source, {FakeDownloads? downloads}) =>
        PageWarmSlot(
          cache: cache,
          findSource: (id) async => source,
          progress: FakeProgress.new,
          downloads: () => downloads,
          images: PageImageWarmer((p) async => Uint8List(1), count: 2),
          cancelPause: Duration.zero,
        );

    setUp(() {
      paced = _PacedSource(
        pageMap: {for (var i = 0; i < 24; i++) '/r/$i': fakePages('/r/$i', 2)},
      );
    });

    test('their page lists are fetched as background work, 20 at most, '
        'and an open then finds them kept', () async {
      slotFor(paced)
          .loaded(key, unreadRows: [for (var i = 0; i < 24; i++) '/r/$i']);
      await pumpEventQueue();
      expect(paced.pageCalls, [for (var i = 0; i < 20; i++) '/r/$i']);
      expect(paced.background, everyElement(isTrue));
      expect(await cache.pages(paced, '/r/3'), hasLength(2));
      expect(paced.pageCalls, hasLength(20), reason: 'kept, not fetched again');
    });

    test('a downloaded chapter is skipped', () async {
      slotFor(
        paced,
        downloads: FakeDownloads({'/r/1': fakePages('/r/1', 1)}),
      ).loaded(key, unreadRows: ['/r/0', '/r/1', '/r/2']);
      await pumpEventQueue();
      expect(paced.pageCalls, ['/r/0', '/r/2']);
    });

    test('downloaded rows do not count against the cap', () async {
      final down = FakeDownloads({
        for (var i = 0; i < 4; i++) '/r/$i': fakePages('/r/$i', 1),
      });
      slotFor(
        paced,
        downloads: down,
      ).loaded(key, unreadRows: [for (var i = 0; i < 24; i++) '/r/$i']);
      await pumpEventQueue();
      expect(paced.pageCalls, [for (var i = 4; i < 24; i++) '/r/$i']);
    });

    test(
      'downloads wait for the prefetch, at most maxHold from its start',
      () async {
        final hold = Completer<void>();
        final blocked = _BlockedSource(hold.future, {
          for (var i = 0; i < 3; i++) '/r/$i': fakePages('/r/$i', 1),
        });
        var now = DateTime.utc(2026, 12, 5);
        final s = PageWarmSlot(
          cache: cache,
          findSource: (id) async => blocked,
          progress: FakeProgress.new,
          downloads: () => null,
          images: PageImageWarmer((p) async => Uint8List(1), count: 2),
          cancelPause: Duration.zero,
          now: () => now,
        );
        var idle = false;
        unawaited(s.idle().then((_) => idle = true));
        await pumpEventQueue();
        expect(idle, isTrue, reason: 'nothing prefetching: at once');
        s.loaded(key, unreadRows: ['/r/0', '/r/1', '/r/2']);
        await pumpEventQueue();
        idle = false;
        unawaited(s.idle().then((_) => idle = true));
        await pumpEventQueue();
        expect(idle, isFalse, reason: 'the prefetch is waiting on its source');
        hold.complete();
        await pumpEventQueue();
        expect(idle, isTrue);
        now = now.add(const Duration(minutes: 5));
        expect(s.idle(), completes, reason: 'past maxHold, at once');
      },
    );

    test('a source without a declared limiter is left alone', () async {
      final plain = FakeSource(pageMap: {'/r/0': fakePages('/r/0', 1)});
      slotFor(plain).loaded(key, unreadRows: ['/r/0']);
      await pumpEventQueue();
      expect(plain.pageCalls, isEmpty);
    });

    test('a shown page cancelling a call pauses the prefetch, which goes on '
        'with the same row', () async {
      final s = _PacedSource(
        pageMap: {for (var i = 0; i < 4; i++) '/r/$i': fakePages('/r/$i', 1)},
        cancelAt: '/r/1',
        cancels: 1,
      );
      slotFor(s).loaded(key, unreadRows: ['/r/0', '/r/1', '/r/2', '/r/3']);
      await pumpEventQueue();
      expect(s.pageCalls, ['/r/0', '/r/1', '/r/1', '/r/2', '/r/3']);
    });

    test('a prefetch cancelled again and again gives up', () async {
      final s = _PacedSource(
        pageMap: {for (var i = 0; i < 4; i++) '/r/$i': fakePages('/r/$i', 1)},
        cancelAt: '/r/1',
      );
      slotFor(s).loaded(key, unreadRows: ['/r/0', '/r/1', '/r/2', '/r/3']);
      await pumpEventQueue();
      expect(s.pageCalls, ['/r/0', ...List.filled(7, '/r/1')]);
    });

    test('a failing row does not stop the next one', () async {
      slotFor(paced).loaded(key, unreadRows: ['/r/404', '/r/0']);
      await pumpEventQueue();
      expect(paced.pageCalls, ['/r/404', '/r/0']);
    });

    test('an open never joins the prefetch of its chapter', () async {
      final s = _PacedSource(pageMap: {'/r/0': fakePages('/r/0', 1)});
      final warm = cache.prefetch(s, '/r/0');
      expect(await cache.pages(s, '/r/0'), hasLength(1));
      expect(await warm, isTrue);
    });
  });
}
