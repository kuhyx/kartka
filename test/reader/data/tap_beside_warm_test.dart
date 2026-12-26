import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/page_warm_slot.dart';
import 'package:kartka/updates/state/update_runner.dart';

import '../support/fakes.dart';
import '../support/phone_limiter.dart';

/// A source whose page lists go through the phone's limiter.
class _Limited extends FakeSource {
  new(this.phone)
    : super(pageMap: {for (var i = 0; i < 9; i++) '/c/$i': _pages(i)});

  final PhoneLimiter phone;

  static List<PageRef> _pages(int i) => fakePages('/c/$i', 8);

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await phone.request();
    return await super.pages(chapterUrl);
  }
}

/// The app beside the phone's limiter, on a fake clock.
class _World {
  new(this.async) {
    quiet = UserQuiet(now: now);
    phone = PhoneLimiter(now);
    source = _Limited(phone);
    slot = PageWarmSlot(
      cache: lists,
      findSource: (_) async => source,
      progress: FakeProgress.new,
      downloads: () => null,
      images: images,
      quiet: () => quiet,
      now: now,
    );
  }

  final FakeAsync async;
  late final now = async.getClock(DateTime.utc(2026)).now;
  late final UserQuiet quiet;
  late final PhoneLimiter phone;
  late final _Limited source;
  late final PageWarmSlot slot;
  final lists = PageListCache(MemoryKeyValueStore());
  late final images = PageImageWarmer((_) async {
    await phone.request();
    return Uint8List(1);
  }, now: now);

  MangaKey key(int i) => mangaKeyOf('fake', '/m/$i');

  void wait(int ms) => async.elapse(Duration(milliseconds: ms));

  /// Taps chapter [i]; returns the milliseconds until its page 1 is there.
  int open(int i) {
    quiet.touched();
    final start = now();
    DateTime? shown;
    runAsShown(() async {
      final pages = await lists.pages(source, '/c/$i');
      await images.load(pages.first);
      shown = now();
    }).ignore();
    wait(20000);
    return shown!.difference(start).inMilliseconds;
  }
}

/// The slowest of [scene] with its tap 0-950 ms later than the first.
int _slowest(int Function(_World w, int shift) scene) {
  var worst = 0;
  for (var shift = 0; shift < 1000; shift += 50) {
    fakeAsync((async) => worst = max(worst, scene(_World(async), shift)));
  }
  return worst;
}

/// "open to page 1 waited on pages" on the phone (d4a6f1c5): MangaFire
/// serves 2 requests a second, an open needs both, and work no one waited
/// for held one or both of them.
void main() {
  test('a chapter tapped during an update run opens within 1 s', () {
    final worst = _slowest((w, shift) {
      UpdateRunner(
        libraryKeys: () async => [for (var i = 0; i < 90; i++) w.key(i)],
        check: (key) async {
          await w.phone.request();
          return UpdateFound(
            key,
            chapters: const [],
            added: const [],
            firstCheck: false,
          );
        },
        quiet: () => w.quiet,
      ).updateAll().ignore();
      w.wait(10000 + shift);
      expect(w.phone.sent, hasLength(greaterThan(8)), reason: 'not held yet');
      w.quiet.touched(); // The manga; its chapter 2.5 s later.
      w.wait(2500);
      return w.open(5);
    });
    expect(worst, lessThan(1000));
  });

  test('a chapter tapped while the sheet warms another opens within 1 s', () {
    final worst = _slowest((w, shift) {
      w.quiet.touched();
      w.slot.warmChapter(w.key(1), '/c/1');
      w.wait(500 + shift);
      return w.open(5);
    });
    expect(worst, lessThan(1000));
  });

  test("a chapter tapped while the feed's first tiles warm opens within "
      '1 s', () {
    final worst = _slowest((w, shift) {
      w.slot.warmLikely([
        for (var i = 1; i < 4; i++) (key: w.key(i), chapterUrl: '/c/$i'),
      ]);
      w.wait(300 + shift);
      w.quiet.touched(); // A tile: its sheet warms the likely chapter.
      w.slot.warmChapter(w.key(4), '/c/4');
      w.wait(1500);
      return w.open(5);
    });
    expect(worst, lessThan(1000));
  });

  test('once the user is quiet, the later images and tiles are fetched', () {
    fakeAsync((async) {
      final w = _World(async);
      w.slot
        ..warmLikely([(key: w.key(1), chapterUrl: '/c/1')])
        ..warmChapter(w.key(2), '/c/2');
      w.wait(30000);
      expect(w.phone.sent, hasLength(5), reason: 'lists 1 + 1, images 3');
    });
  });
}
