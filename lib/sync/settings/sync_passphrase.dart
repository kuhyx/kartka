/// The sync passphrase (DOCS-contracts-runtime §16): what synced secrets
/// are sealed under on a device that signed in with Google, which leaves
/// crdt_sync_flutter an empty sync password.
///
/// Entered once per device and kept in `KartkaPlatform.secrets` under a key
/// the sync catalogue does not list, so it never leaves the device. A device
/// without one falls back to its sync account password, as before.
///
/// An uninstall wipes the keystore, so the passphrase is mirrored into the
/// platform's `keep` store (a per-app folder on shared storage on Android,
/// like the local library) and restored from there on a fresh install: the
/// synced tracker logins then open on the first launch with nothing typed
/// (kuhy 2026-12-07). Without the keep store (no all-files access yet, or not
/// Android) it behaves as before.
library;

import 'dart:convert';

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show storedAccount;
import 'package:kartka/platform/blob_store.dart';
import 'package:kartka/platform/key_value_store.dart';

/// The sync account password crdt_sync_flutter keeps in the keystore, or
/// null when this device has none (a Google or seeded-session sign-in).
Future<String?> storedSyncPassword() async {
  final password = (await storedAccount())?.password;
  return password == null || password.isEmpty ? null : password;
}

/// The passphrase's key in the secret store.
const String kSyncPassphraseKey = 'sync.passphrase';

/// The passphrase's key in the keep store.
const String kKeepPassphraseKey = 'sync-passphrase.txt';

/// This device's key source for synced secrets.
class SyncPassphrase {
  /// Reads and writes [secrets]; [fallback] is the sync password.
  const new(this.secrets, {this.fallback = storedSyncPassword, this.keep});

  /// The platform's secret store (written directly, never synced).
  final KeyValueStore secrets;

  /// The sync account password; null when this device has none.
  final Future<String?> Function() fallback;

  /// The store that outlives an uninstall; null where there is none.
  final BlobStore? keep;

  /// Whether this device has a passphrase of its own.
  Future<bool> get isSet async => await _stored() != null;

  /// The passphrase, else the sync password, else null.
  Future<String?> key() async => await _stored() ?? await fallback();

  /// Stores [passphrase]; it must not be empty.
  Future<void> set(String passphrase) {
    if (passphrase.isEmpty) {
      throw ArgumentError.value(passphrase, 'passphrase', 'is empty');
    }
    return _setBoth(passphrase);
  }

  Future<void> _setBoth(String passphrase) async {
    await secrets.set(kSyncPassphraseKey, passphrase);
    try {
      await keep?.put(kKeepPassphraseKey, utf8.encode(passphrase));
    } on Object {
      // keep copy not available yet (all-files access not granted)
    }
  }

  Future<String?> _stored() async {
    final stored = await secrets.get(kSyncPassphraseKey);
    if (stored != null && stored.isNotEmpty) return stored;
    // A fresh install: take the passphrase back from the keep copy.
    try {
      final bytes = await keep?.get(kKeepPassphraseKey);
      final kept = bytes == null ? null : utf8.decode(bytes).trim();
      if (kept == null || kept.isEmpty) return null;
      await secrets.set(kSyncPassphraseKey, kept);
      return kept;
    } on Object {
      return null;
    }
  }
}
