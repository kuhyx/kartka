import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/browse/state/browse_language_store.dart';
import 'package:kartka/browse/state/chapter_store.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/core/source/stored_chapters.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

/// A detail open shows what the source already holds before its refresh
/// (details.refresh, 2d26b6d5).
void main() {
  Future<(MangaDetailController, List<Future<Object?>>)> open({
    required bool stored,
  }) async {
    final sources = SourceRegistry([
      StaticSourceProvider([FakeSource('mangadex')]),
    ]);
    await Future<void>.delayed(Duration.zero);
    final yields = <Future<Object?>>[];
    final chapters = ChapterStore(sources.byId);
    if (stored) await chapters.load(mangaKeyOf('mangadex', '/m/1'));
    final deps = BrowseDeps(
      sources: sources,
      languages: BrowseLanguageStore(MemoryKeyValueStore()),
      chapters: chapters,
      library: FakeLibrary(),
      progress: FakeProgress(),
      coversYieldTo: yields.add,
      clock: () => DateTime.utc(2026, 12, 9),
    );
    final c = MangaDetailController(
      deps,
      sourceId: 'mangadex',
      mangaUrl: '/m/1',
    );
    return (c, yields);
  }

  test('a stored list refreshes behind covers: no yield', () async {
    final (c, yields) = await open(stored: true);
    await c.load();
    expect(yields, isEmpty);
  });

  Future<void> holdingOpen({required bool warm}) async {
    final src = _Holding('mangadex')..chaptersGate = Completer<void>();
    final sources = SourceRegistry([
      StaticSourceProvider([src]),
    ]);
    await Future<void>.delayed(Duration.zero);
    final deps = BrowseDeps(
      sources: sources,
      languages: BrowseLanguageStore(MemoryKeyValueStore()),
      chapters: ChapterStore(sources.byId),
      library: FakeLibrary(),
      progress: FakeProgress(),
      clock: () => DateTime.utc(2026, 12, 9),
    );
    // A tap takes the entry a hover started: the path of a real open.
    if (warm) {
      deps.prefetch.warm(
        deps,
        const MangaSummary(sourceId: 'mangadex', url: '/m/1', title: 'M'),
      );
    }
    final c = MangaDetailController(
      deps,
      sourceId: 'mangadex',
      mangaUrl: '/m/1',
    );
    final loading = c.load();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    // The list call is still held: the stored rows are what shows.
    expect(c.loading, isTrue);
    expect(c.chapters.map((x) => x.url), ['/c/9']);
    src.chaptersGate!.complete();
    await loading;
    expect(c.chapters, hasLength(3));
  }

  test('a source that holds chapters shows them before the refresh', () {
    return holdingOpen(warm: false);
  });

  test('a hovered tile (prefetch) shows the held chapters too', () {
    return holdingOpen(warm: true);
  });
}

/// A source holding one chapter; the full list waits for [chaptersGate].
class _Holding extends FakeSource implements StoredChapters {
  new(super.id);

  @override
  Future<List<ChapterInfo>> storedChapters(String mangaUrl) async => const [
    ChapterInfo(url: '/c/9', name: 'Ch. 9', number: 9),
  ];
}
