import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/library/data/local_library_repository.dart';
import 'package:kartka/site/shelve_imports.dart';
import 'package:kartka/sources/local/local_library.dart';

import '../sources/local/fakes.dart';
import '../sources/local/zip_builder.dart';

void main() {
  test('a new manga is shelved once, and stays off once removed', () async {
    final local = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
    );
    final shelf = LocalLibraryRepository(MemoryKeyValueStore());
    final sub = await shelveImports(local, shelf);
    addTearDown(sub.cancel);

    await local.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
    ]);
    await pumpEventQueue();
    final shelved = (await shelf.watch().first).single;
    expect(shelved.title, 'Blue Lock');
    expect(shelved.coverUrl, isNotNull);

    await shelf.remove(shelved.key);
    await local.importFiles([
      picked('bl-2.cbz', cbz('Blue Lock', '2', ['b.png'])),
    ]);
    await pumpEventQueue();
    expect(await shelf.watch().first, isEmpty);
  });
}

/// A CBZ of [pages] whose ComicInfo names [series] and chapter [number].
Uint8List cbz(String series, String number, List<String> pages) => buildZip({
  'ComicInfo.xml': comicInfoXml(series: series, number: number),
  for (final page in pages) page: tinyPng,
});
