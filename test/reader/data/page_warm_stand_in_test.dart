import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/background_paced.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/page_warm_slot.dart';

import '../../support/fake_stand_in.dart';
import '../support/fakes.dart';

class _Blocks extends FakeSource implements BackgroundPaced {
  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    pageCalls.add(chapterUrl);
    throw const FakeBlock();
  }
}

/// The details screen's warm-up of a manga whose source blocks this device
/// (bcf6a474).
void main() {
  test('the Continue chapter comes from another source, the rows are not '
      'asked', () async {
    final own = _Blocks();
    final other = FakeSource(
      id: 'other',
      pageMap: {'/c/1': fakePages('/c/1', 3)},
    );
    final standIns = FakeStandIns(other);
    final images = <String>[];
    PageWarmSlot(
      cache: PageListCache(MemoryKeyValueStore()),
      findSource: (_) async => own,
      progress: FakeProgress.new,
      downloads: () => null,
      images: PageImageWarmer((p) async {
        images.add(p.imageUrl);
        return Uint8List(1);
      }, count: 2),
      standIns: () => standIns,
    ).loaded(
      mangaKeyOf('fake', '/m/1'),
      firstUnread: '/c/1',
      unreadRows: ['/c/2', '/c/3'],
    );
    await pumpEventQueue();
    expect(other.pageCalls, ['/c/1']);
    expect(images, hasLength(2));
    expect(own.pageCalls, ['/c/1']);
  });

  test('a slow block leaves no mark that hides it', () async {
    var now = DateTime.utc(2026, 12, 23);
    final cache = PageListCache(MemoryKeyValueStore(), now: () => now);
    final own = _SlowBlock(() => now = now.add(const Duration(seconds: 20)));
    for (var i = 0; i < 2; i++) {
      await expectLater(cache.pages(own, '/c/1'), throwsA(isA<FakeBlock>()));
    }
    expect(own.pageCalls, hasLength(2));
  });
}

class _SlowBlock extends _Blocks {
  new(this.wait);

  final void Function() wait;

  @override
  Future<List<PageRef>> pages(String chapterUrl) {
    wait();
    return super.pages(chapterUrl);
  }
}
