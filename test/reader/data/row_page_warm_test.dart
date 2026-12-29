import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/background_paced.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/page_warm_slot.dart';

import '../support/fakes.dart';

/// MangaPill as measured on 2026-12-29: a page list takes 0.3 s, an image
/// its CDN does not hold 1.5 s. A shown page cancels the background calls.
class _Host {
  final _background = <Completer<void>>{};

  Future<void> answer(int ms) {
    final done = Completer<void>();
    if (isBackgroundCall) _background.add(done);
    Timer(Duration(milliseconds: ms), () {
      if (!done.isCompleted) done.complete();
      _background.remove(done);
    });
    return done.future;
  }

  void cancelBackground() {
    for (final call in _background.toList()) {
      call.completeError(const ExtensionCallCancelled());
    }
    _background.clear();
  }
}

class _MangaPill extends FakeSource implements BackgroundPaced {
  new(this.host)
    : super(pageMap: {for (var i = 0; i < 41; i++) '/c/$i': _pages(i)});

  final _Host host;

  static List<PageRef> _pages(int i) => fakePages('/c/$i', 20);

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await host.answer(300);
    return await super.pages(chapterUrl);
  }
}

/// The app on a manga whose Continue is chapter 10; 15 is the newest, or [visit]'s
/// `newest`.
class _World {
  new(this.async) {
    slot = PageWarmSlot(
      cache: lists,
      findSource: (_) async => source,
      progress: () => FakeProgress(
        initial: ReadingProgress(
          key: _key,
          chapterUrl: '/c/10',
          chapterNumber: 10,
          page: 0,
          readAt: DateTime.utc(2026, 12, 29),
        ),
      ),
      downloads: () => null,
      images: images,
      now: now,
    );
  }

  static final _key = mangaKeyOf('fake', '/m/1');

  final FakeAsync async;
  late final now = async.getClock(DateTime.utc(2026)).now;
  final host = _Host();
  late final source = _MangaPill(host);
  late final PageWarmSlot slot;
  final lists = PageListCache(MemoryKeyValueStore());
  final fetched = <String>[];
  late final images = PageImageWarmer((p) async {
    await host.answer(1500);
    fetched.add(p.imageUrl);
    return Uint8List(1);
  }, now: now);

  void visit(int ms, {int newest = 15}) {
    slot.loaded(_key, unreadRows: [for (var i = newest; i > 9; i--) '/c/$i']);
    async.elapse(Duration(milliseconds: ms));
  }

  /// The list stops with chapters [from] down to [to] on screen for [ms].
  void scrollTo(int from, int to, int ms) {
    slot.rowsSeen(_key, [for (var i = from; i >= to; i--) '/c/$i']);
    async.elapse(Duration(milliseconds: ms));
  }

  /// Page 1 images fetched so far, by chapter.
  List<int> get firsts => [
    for (final url in fetched)
      if (url.endsWith('/0.png')) int.parse(url.split('/')[4]),
  ];

  /// Taps chapter [i] and reads [read] pages of it; returns the
  /// milliseconds until its page 1 is there.
  int open(int i, {int read = 1}) {
    final start = now();
    DateTime? shown;
    host.cancelBackground();
    runAsShown(() async {
      final pages = await lists.pages(source, '/c/$i');
      for (final page in pages.take(read)) {
        await images.load(page);
        shown ??= now();
      }
    }).ignore();
    async.elapse(Duration(seconds: 2 + 2 * read));
    return shown!.difference(start).inMilliseconds;
  }
}

/// He read chapter 10, went back and tapped the newest one: "page waited on
/// open" (0e89adae, 28fffd0a). Only Continue's page 1 was fetched ahead.
void main() {
  test('the newest chapter shows page 1 within 1 s of the tap', () {
    fakeAsync((async) {
      final took = (_World(async)..visit(5000)).open(15);
      expect(took, lessThan(1000), reason: 'took $took ms');
    });
  });

  test('also after Continue was read to its end', () {
    fakeAsync((async) {
      final w = _World(async)
        ..visit(5000)
        ..open(10, read: 20);
      final took = w.open(15);
      expect(took, lessThan(1000), reason: 'took $took ms');
    });
  });

  test('a prefetch cancelled by an open goes on after it', () {
    fakeAsync((async) {
      final w = _World(async)
        ..visit(2500)
        ..open(9, read: 5);
      final took = w.open(15);
      expect(took, lessThan(1000), reason: 'took $took ms');
    });
  });

  // On the phone: row 8, 18 s after the manga opened, waited on MangaPill's
  // CDN, as only the first 4 rows had their page 1.
  for (final (row, after) in [(8, 18), (20, 40)]) {
    test('row $row shows page 1 within 1 s, $after s after the visit', () {
      fakeAsync((async) {
        final w = _World(async)..visit(after * 1000, newest: 40);
        final took = w.open(41 - row);
        expect(took, lessThan(1000), reason: 'took $took ms');
      });
    });
  }

  test('images on their way do not hold the page lists of later rows', () {
    fakeAsync((async) {
      final w = _World(async)..visit(9000, newest: 40);
      expect(w.lists.kept(w.source, '/c/21'), isNotNull);
    });
  });

  test('20 rows at most cost an image each, the newest first', () {
    fakeAsync((async) {
      final w = _World(async)..visit(120000, newest: 40);
      expect(w.fetched.where((url) => url.endsWith('/0.png')), [
        'https://img.test/c/10/0.png',
        for (var i = 40; i > 20; i--) 'https://img.test/c/$i/0.png',
      ]);
    });
  });

  // On the phone row 33 took 1.6 s: nothing past row 20 was fetched ahead.
  group('a row past the first 20', () {
    test('shows page 1 within 1 s once it was on screen', () {
      fakeAsync((async) {
        final w = _World(async)
          ..visit(40000, newest: 40)
          ..scrollTo(14, 2, 14000);
        final took = w.open(8);
        expect(took, lessThan(1000), reason: 'took $took ms');
      });
    });

    test('goes before the first 20 that are still on their way', () {
      fakeAsync((async) {
        final w = _World(async)
          ..visit(3000, newest: 40)
          ..scrollTo(14, 12, 7000);
        expect(w.firsts.toSet(), containsAll([14, 13, 12]));
        expect(w.firsts, isNot(contains(35)));
        async.elapse(const Duration(seconds: 60));
        expect(w.firsts, containsAll([for (var i = 40; i > 20; i--) i]));
      });
    });

    test('is dropped when the list moves on, or another manga opens', () {
      fakeAsync((async) {
        final w = _World(async)
          ..visit(40000, newest: 40)
          ..scrollTo(20, 11, 500)
          ..scrollTo(8, 7, 20000);
        expect(w.firsts, containsAll([8, 7]));
        expect(w.firsts, isNot(contains(18)));
        w
          ..scrollTo(6, 1, 500)
          ..slot.opened('fake|/m/2');
        async.elapse(const Duration(seconds: 20));
        expect(w.firsts, isNot(contains(3)));
      });
    });

    test('goes on after an open cancelled it', () {
      fakeAsync((async) {
        final w = _World(async)
          ..visit(40000, newest: 40)
          ..scrollTo(6, 4, 700)
          ..open(9, read: 5);
        final took = w.open(6);
        expect(took, lessThan(1000), reason: 'took $took ms');
      });
    });
  });
}
