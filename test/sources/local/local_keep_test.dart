// LocalLibrary's uninstall-surviving keep store copy + fresh-install restore.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/blob_store.dart';
import 'package:kartka/sources/local/local_library.dart';

import 'fakes.dart';
import 'zip_builder.dart';

/// A [BlobStore] that throws from every call, standing in for a keep store
/// whose directory is unreadable (e.g. permission revoked mid-run).
class ThrowingBlobStore implements BlobStore {
  @override
  Future<void> put(String key, Uint8List bytes) async =>
      throw StateError('keep write failed');

  @override
  Future<Uint8List?> get(String key) async =>
      throw StateError('keep read failed');

  @override
  Future<void> delete(String key) async =>
      throw StateError('keep delete failed');

  @override
  Future<List<String>> list(String prefix) async =>
      throw StateError('keep list failed');
}

/// A keep store that is unreadable until [granted] flips, like all-files
/// access granted after the first launch.
class LateGrantBlobStore extends MemoryBlobStore {
  bool granted = false;

  void _check() {
    if (!granted) throw StateError('all-files access not granted');
  }

  @override
  Future<Uint8List?> get(String key) async {
    _check();
    return await super.get(key);
  }

  @override
  Future<List<String>> list(String prefix) async {
    _check();
    return await super.list(prefix);
  }
}

Uint8List cbz(String series, String number, List<String> pages) => buildZip({
  'ComicInfo.xml': comicInfoXml(series: series, number: number),
  for (final page in pages) '0000$page': utf8.encode('$series-$number-$page'),
});

void main() {
  final now = DateTime.utc(2026, 1, 2);

  test('an import is copied to the keep store', () async {
    final blobs = MemoryBlobStore();
    final kv = MemoryKeyValueStore();
    final keepStore = MemoryBlobStore();
    final lib = LocalLibrary(
      blobs: blobs,
      kv: kv,
      keep: keepStore,
      clock: () => now,
    );
    final report = await lib.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
    ]);
    expect(report.chapters, 1);

    final keys = await keepStore.list('local/');
    expect(keys, isNotEmpty);
    expect(keys, contains('local/index.json'));
  });

  test('a fresh install restores the library from the keep store', () async {
    final blobs1 = MemoryBlobStore();
    final kv1 = MemoryKeyValueStore();
    final keep = MemoryBlobStore();
    final a = LocalLibrary(
      blobs: blobs1,
      kv: kv1,
      keep: keep,
      clock: () => now,
    );
    final report = await a.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
      picked('sl-1.cbz', cbz('Solo Leveling', '1', ['s.png'])),
    ]);
    expect(report.chapters, 2);

    // A fresh install: new empty app storage, but the keep store survived.
    final blobs2 = MemoryBlobStore();
    final kv2 = MemoryKeyValueStore();
    final b = LocalLibrary(
      blobs: blobs2,
      kv: kv2,
      keep: keep,
      clock: () => now,
    );
    final indexB = await b.load();
    expect(
      indexB.manga.map((m) => m.title).toList(),
      (await a.load()).manga.map((m) => m.title).toList(),
    );
    // The page bytes were copied back into the app's blob store.
    final blobKeys = await blobs1.list('local/');
    expect(blobKeys, isNotEmpty);
    for (final key in blobKeys) {
      expect(
        await blobs2.get(key),
        isNotNull,
        reason: 'missing $key after restore',
      );
    }
  });

  test('an existing index is never overwritten by the keep copy', () async {
    final keep = MemoryBlobStore();
    final a = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
      keep: keep,
      clock: () => now,
    );
    await a.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
    ]);

    // This install already has its own library: the keep copy must not win.
    final blobs2 = MemoryBlobStore();
    final kv2 = MemoryKeyValueStore();
    final own = LocalLibrary(blobs: blobs2, kv: kv2, clock: () => now);
    await own.importFiles([
      picked('sl-1.cbz', cbz('Solo Leveling', '1', ['s.png'])),
    ]);
    final ownIndex = await kv2.get(LocalLibrary.indexKey);

    final b = LocalLibrary(
      blobs: blobs2,
      kv: kv2,
      keep: keep,
      clock: () => now,
    );
    final loaded = await b.load();
    expect(loaded.manga.map((m) => m.title).toList(), ['Solo Leveling']);
    expect(await kv2.get(LocalLibrary.indexKey), ownIndex);
  });

  test('a keep store without an index restores nothing', () async {
    final keep = MemoryBlobStore();
    await keep.put('local/x/0000', Uint8List.fromList([1]));
    final blobs = MemoryBlobStore();
    final kv = MemoryKeyValueStore();
    final lib = LocalLibrary(blobs: blobs, kv: kv, keep: keep);
    expect((await lib.load()).manga, isEmpty);
    expect(await blobs.list('local/'), isEmpty);
    expect(await kv.get(LocalLibrary.indexKey), isNull);
  });

  test('an unreadable keep store loads an empty library', () async {
    final lib = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
      keep: ThrowingBlobStore(),
    );
    expect((await lib.load()).manga, isEmpty);
  });

  test('a failing keep store never fails an import', () async {
    final library = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
      keep: ThrowingBlobStore(),
      clock: () => now,
    );
    final report = await library.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
    ]);
    expect(report.chapters, 1);
    expect((await library.load()).manga.single.chapters, hasLength(1));
  });

  test('a grant after the first load restores without a restart', () async {
    final keep = LateGrantBlobStore()..granted = true;
    final a = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
      keep: keep,
      clock: () => now,
    );
    await a.importFiles([
      picked('bl-1.cbz', cbz('Blue Lock', '1', ['a.png'])),
    ]);

    // Reinstall: empty app storage, keep store locked until the user grants.
    keep.granted = false;
    final b = LocalLibrary(
      blobs: MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
      keep: keep,
      clock: () => now,
    );
    final restored = b.changes.first;
    expect((await b.load()).manga, isEmpty);

    keep.granted = true;
    expect((await b.load()).manga.map((m) => m.title), ['Blue Lock']);
    expect((await restored).manga, hasLength(1));
  });
}
