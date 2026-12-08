// coverage:ignore-file
// phone-slot: shared dir derived from packageName in MainActivity.kt
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kartka/platform/blob_store.dart';
import 'package:kartka/platform/io/file_stores.dart';

const _channel = MethodChannel('kartka/keep_storage');

/// The keep store: shared storage that outlives an uninstall.
///
/// All-files access is revoked by an uninstall, so a reinstall starts
/// without it. The grant arrives while the app runs, so the directory is
/// looked up on every call, not once at startup: right after the grant the
/// store works without a restart. Until then every call throws
/// [StateError], which callers treat as "keep copy not available yet".
Future<BlobStore> openKeepStore() async {
  final store = _GrantedKeepStore();
  if (await store._dir() == null) {
    try {
      await _channel.invokeMethod<void>('request');
    } on Object {
      // not Android, or no channel: stays unavailable
    }
  }
  return store;
}

class _GrantedKeepStore implements BlobStore {
  Future<String?> _dir() async {
    try {
      return await _channel.invokeMethod<String>('dir');
    } on Object {
      return null;
    }
  }

  Future<BlobStore> _store() async {
    final dir = await _dir();
    if (dir == null) throw StateError('all-files access not granted');
    return FileBlobStore(Directory(dir));
  }

  @override
  Future<void> put(String key, Uint8List bytes) async =>
      await (await _store()).put(key, bytes);

  @override
  Future<Uint8List?> get(String key) async => await (await _store()).get(key);

  @override
  Future<void> delete(String key) async => await (await _store()).delete(key);

  @override
  Future<List<String>> list(String prefix) async =>
      await (await _store()).list(prefix);
}
