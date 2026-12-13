import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/browse/state/browse_language_store.dart';
import 'package:kartka/browse/state/chapter_store.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

/// Records whether each call ran as the reader's look-ahead.
class _Spy extends FakeSource {
  new(super.id);

  final ahead = <String, bool>{};
  final kept = <String, bool>{};

  @override
  Future<MangaDetails> details(String mangaUrl) {
    ahead['details'] = isAheadCall;
    kept['details'] = isAheadKept;
    return super.details(mangaUrl);
  }

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) {
    ahead['chapters'] = isAheadCall;
    kept['chapters'] = isAheadKept;
    return super.chapters(mangaUrl);
  }
}

/// 4737fcec: a tap on a chapter row while the details screen refreshes the
/// list it already shows must not queue behind that refresh's requests
/// (MangaFire's chapter list is five paged requests, ~3 s in its limiter).
void main() {
  late _Spy src;
  late ChapterStore chapters;
  late BrowseDeps deps;
  final key = mangaKeyOf('mangadex', '/m/1');

  setUp(() {
    src = _Spy('mangadex');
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
    );
  });

  test('a refresh of a list already stored runs as look-ahead', () async {
    await chapters.load(key); // a past visit
    src.ahead.clear();
    final c = MangaDetailController(
      deps,
      sourceId: 'mangadex',
      mangaUrl: '/m/1',
    );
    await c.load();
    expect(src.ahead, {'details': true, 'chapters': true});
    // 708f9d51: the reader's cancelAhead on leave must not fail them.
    expect(src.kept, {'details': true, 'chapters': true});
  });

  test('a first visit asks as a shown page', () async {
    final c = MangaDetailController(
      deps,
      sourceId: 'mangadex',
      mangaUrl: '/m/1',
    );
    await c.load();
    expect(src.ahead, {'details': false, 'chapters': false});
  });
}
