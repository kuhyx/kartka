/// [BlobStore] in IndexedDB: the public browser build keeps the visitor's
/// pages and covers here (the desktop build keeps them in the wrapper).
library;

import 'dart:typed_data';

import 'package:idb_shim/idb.dart';
import 'package:kartka/platform/blob_store.dart';

/// Keyed files over one IndexedDB object store.
class IdbBlobStore implements BlobStore {
  new _(this._db);

  static const _objects = 'blobs';

  final Database _db;

  /// Opens (creating if needed) the store named [database] in [factory].
  static Future<IdbBlobStore> open(
    IdbFactory factory, {
    String database = 'kartka-blobs',
  }) async {
    final db = await factory.open(
      database,
      version: 1,
      onUpgradeNeeded: (event) => event.database.createObjectStore(_objects),
    );
    return IdbBlobStore._(db);
  }

  Future<T> _run<T>(String mode, Future<T> Function(ObjectStore s) body) async {
    final txn = _db.transaction(_objects, mode);
    final result = await body(txn.objectStore(_objects));
    await txn.completed;
    return result;
  }

  @override
  Future<void> put(String key, Uint8List bytes) {
    checkBlobKey(key);
    return _run(idbModeReadWrite, (s) => s.put(bytes, key));
  }

  @override
  Future<Uint8List?> get(String key) async {
    checkBlobKey(key);
    final value = await _run(idbModeReadOnly, (s) => s.getObject(key));
    return switch (value) {
      null => null,
      final Uint8List bytes => bytes,
      _ => Uint8List.fromList((value as List).cast<int>()),
    };
  }

  @override
  Future<void> delete(String key) {
    checkBlobKey(key);
    return _run(idbModeReadWrite, (s) => s.delete(key));
  }

  @override
  Future<List<String>> list(String prefix) async {
    final keys = await _run(idbModeReadOnly, (s) => s.getAllKeys());
    return [
      for (final key in keys.cast<String>())
        if (key.startsWith(prefix)) key,
    ]..sort();
  }
}
