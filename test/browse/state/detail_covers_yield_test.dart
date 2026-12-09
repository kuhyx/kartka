import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/browse/state/browse_language_store.dart';
import 'package:kartka/browse/state/chapter_store.dart';
import 'package:kartka/browse/state/detail_prefetch.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

const _tile = MangaSummary(
  sourceId: 'mangadex',
  url: '/m/1',
  title: 'Tile title',
  coverUrl: 'https://img.test/tile.jpg',
);

/// details.chapters took up to 5.3 s on MangaFire: the grid's queued covers
/// share the source's rate limiter with the chapter list (89e1ec6e did the
/// same for browse pages), so a list the reader waits on holds them back.
void main() {
  late FakeSource src;
  late ChapterStore chapters;
  late List<Future<Object?>> yielded;
  late BrowseDeps deps;
  final key = mangaKeyOf('mangadex', '/m/1');

  setUp(() {
    src = FakeSource('mangadex');
    yielded = [];
    final sources = SourceRegistry([
      StaticSourceProvider([src]),
    ]);
    chapters = ChapterStore(sources.byId, kv: MemoryKeyValueStore());
    deps = BrowseDeps(
      sources: sources,
      languages: BrowseLanguageStore(MemoryKeyValueStore()),
      chapters: chapters,
      library: FakeLibrary(),
      progress: FakeProgress(),
      coversYieldTo: yielded.add,
    );
  });

  MangaDetailController open() =>
      MangaDetailController(deps, sourceId: 'mangadex', mangaUrl: '/m/1');

  test('opening a manga with no stored list holds covers back', () async {
    src.chaptersGate = Completer<void>();
    final c = open();
    final loading = c.load();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(yielded, hasLength(1));
    src.chaptersGate!.complete();
    await loading;
    c.dispose();
  });

  test(
    'a stored list refreshed behind the screen leaves covers alone',
    () async {
      await chapters.load(key); // a past visit
      final c = open();
      await c.load();
      expect(yielded, isEmpty);
      c.dispose();
    },
  );

  test('a hover or press holds covers back for the fetch it starts', () async {
    src.chaptersGate = Completer<void>();
    deps.prefetch.warm(deps, _tile);
    deps.prefetch.warm(deps, _tile); // a second hover starts nothing
    expect(yielded, hasLength(1));
    src.chaptersGate!.complete();
    await yielded.single;
  });

  test(
    'with the real cover cache, a cover waits for the list, then goes',
    () async {
      final started = <String>[];
      final png = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        ...utf8.encode('x'),
      ]);
      final cache = CoverCache(
        load: (url) async {
          started.add(url);
          return png;
        },
        releaseGrace: Duration.zero,
      );
      final sources = SourceRegistry([
        StaticSourceProvider([src]),
      ]);
      deps = BrowseDeps(
        sources: sources,
        languages: BrowseLanguageStore(MemoryKeyValueStore()),
        chapters: ChapterStore(sources.byId, kv: MemoryKeyValueStore()),
        library: FakeLibrary(),
        progress: FakeProgress(),
        coversYieldTo: cache.yieldTo,
      );
      src.chaptersGate = Completer<void>();
      final c = open();
      final loading = c.load();
      await pumpEventQueue();
      unawaited(cache.get('https://a.test/1.jpg'));
      await pumpEventQueue();
      expect(started, isEmpty); // the chapter list goes first on the limiter
      src.chaptersGate!.complete();
      await loading;
      await pumpEventQueue();
      expect(started, ['https://a.test/1.jpg']);
      c.dispose();
    },
  );
}
