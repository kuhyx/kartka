import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:kartka/platform/web/idb_blob_store.dart';

void main() {
  test('puts, gets, lists by prefix, deletes and survives a reopen', () async {
    final factory = newIdbFactoryMemory();
    final store = await IdbBlobStore.open(factory);
    expect(await store.get('pages/a'), isNull);
    await store.put('pages/b', Uint8List.fromList([2]));
    await store.put('pages/a', Uint8List.fromList([1]));
    await store.put('covers/c', Uint8List.fromList([3]));
    expect(await store.list('pages/'), ['pages/a', 'pages/b']);
    await store.delete('pages/b');
    await store.delete('pages/missing');
    final again = await IdbBlobStore.open(factory);
    expect(await again.get('pages/a'), [1]);
    expect(await again.list('pages/'), ['pages/a']);
  });

  test('refuses a key that is not a blob key', () async {
    final store = await IdbBlobStore.open(newIdbFactoryMemory());
    expect(() => store.put('../x', Uint8List(0)), throwsArgumentError);
  });
}
