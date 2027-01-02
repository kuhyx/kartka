import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/browse/state/browse_language_store.dart';
import 'package:kartka/browse/state/chapter_store.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

/// MangaFire's limiter: 2 requests per rolling second for the whole source,
/// first come first served, each request then takes [latency].
class _Limiter {
  _Limiter(this.latency, this.now);

  final Duration Function() now;

  final Duration latency;
  final _admitted = <Duration>[];
  Future<void> _tail = Future<void>.value();

  Future<void> request() {
    final done = _tail.then((_) async {
      while (true) {
        final at = now();
        _admitted.removeWhere((t) => at - t >= const Duration(seconds: 1));
        if (_admitted.length < 2) break;
        await Future<void>.delayed(
          _admitted.first + const Duration(seconds: 1) - at,
        );
      }
      _admitted.add(now());
    });
    _tail = done;
    return done.then((_) => Future<void>.delayed(latency));
  }
}

/// A chapter list of [pages] sequential paged requests (MangaFire: five).
class _PagedSource extends FakeSource {
  _PagedSource(super.id, this.limiter, this.requests);

  final _Limiter limiter;
  final int requests;

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    for (var i = 0; i < requests; i++) {
      await limiter.request();
    }
    return chapterList;
  }

  @override
  Future<MangaDetails> details(String mangaUrl) => super.details(mangaUrl);
}

/// Seconds from the tap on a manga to its chapter list on screen, with a
/// grid of [covers] uncached covers loading on the same limiter. Sandbox of
/// the details.chapters wait (kartka 76a48d82: 5.3 s on MangaFire).
Duration _wait({required bool yieldCovers, int covers = 12}) {
  late Duration shown;
  fakeAsync((async) {
    final limiter = _Limiter(
      const Duration(milliseconds: 300),
      () => async.elapsed,
    );
    final src = _PagedSource('mangadex', limiter, 5);
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      ...utf8.encode('x'),
    ]);
    final cache = CoverCache(
      load: (url) async {
        await limiter.request();
        return png;
      },
      releaseGrace: Duration.zero,
    );
    final sources = SourceRegistry([
      StaticSourceProvider([src]),
    ]);
    final deps = BrowseDeps(
      sources: sources,
      languages: BrowseLanguageStore(MemoryKeyValueStore()),
      chapters: ChapterStore(sources.byId, kv: MemoryKeyValueStore()),
      library: FakeLibrary(),
      progress: FakeProgress(),
      coversYieldTo: yieldCovers ? cache.yieldTo : null,
    );
    for (var i = 0; i < covers; i++) {
      unawaited(cache.get('https://a.test/$i.jpg'));
    }
    async.flushMicrotasks();
    final c = MangaDetailController(
      deps,
      sourceId: 'mangadex',
      mangaUrl: '/m/1',
    );
    unawaited(c.load());
    var elapsed = Duration.zero;
    while (c.chapters.isEmpty && elapsed < const Duration(seconds: 60)) {
      async.elapse(const Duration(milliseconds: 50));
      elapsed += const Duration(milliseconds: 50);
    }
    shown = elapsed;
    // Let the rest finish so no timer outlives the test.
    async.elapse(const Duration(minutes: 2));
    c.dispose();
  });
  return shown;
}

void main() {
  test('the chapter list goes before the grid covers on the limiter', () {
    final before = _wait(yieldCovers: false);
    final after = _wait(yieldCovers: true);
    // ignore: avoid_print
    print(
      'details.chapters sandbox: ${before.inMilliseconds} ms '
      'without the yield, ${after.inMilliseconds} ms with it',
    );
    expect(after, lessThan(before));
    // Five requests at 2 a second need 2 s alone, plus the 2 covers already
    // on the wire at the tap: the sandbox floor is about 3.3 s.
    expect(after, lessThan(const Duration(milliseconds: 3500)));
  });
}
