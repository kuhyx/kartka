import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../support/fakes.dart';
import 'session_fixture.dart';

/// The open's page list is asked for as a shown call, so the Suwayomi
/// client sends it past its queue of other calls (971debc8).
class _Source extends FakeSource {
  _Source() : super(pageMap: {'/c/2': fakePages('/c/2', 3)});

  final shown = <bool>[];

  @override
  Future<List<PageRef>> pages(String chapterUrl) {
    shown.add(isShownCall);
    return super.pages(chapterUrl);
  }
}

void main() {
  test('open asks for the page list as a shown call', () async {
    final src = _Source();
    final f = SessionFixture();
    final s = f.make(
      source: src,
      pageLists: PageListCache(MemoryKeyValueStore()),
    );
    await s.open();
    expect(src.shown, [true]);
  });

  test('a warm of the same list is not a shown call', () async {
    final src = _Source();
    final MangaSource source = src;
    final cache = PageListCache(MemoryKeyValueStore());
    await cache.pages(source, '/c/2');
    expect(src.shown, [false]);
  });
}
