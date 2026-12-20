import 'dart:typed_data';

import 'package:kartka/platform/blob_store.dart';

/// Largest file kartka stores for something it downloaded: 10 MB, counted
/// the way Android's Files app counts (10 000 000 bytes), kuhy 2026-12-20.
const int maxStoredFileBytes = 10 * 1000 * 1000;

/// Re-encodes an image to at most [maxBytes], or returns `null` / throws
/// (the reason) when it cannot (not an image, or no smaller encoding fits).
typedef ImageShrinker = Future<Uint8List?> Function(
  Uint8List bytes,
  int maxBytes,
);

/// Told about a file stored over the cap anyway: its blob [key] (or path),
/// its [bytes] and why it could not be shrunk (`oversize_report.dart`
/// turns this into an error report, so a board ticket fixes the cause).
typedef OversizeKept = void Function(
  String key,
  Uint8List bytes,
  String reason,
);

/// [bytes], shrunk by [shrink] when they are over [maxBytes].
///
/// Returns [bytes] itself when they fit, or when [shrink] fails, throws or
/// returns something still too big: a page that cannot be made smaller is
/// kept as it is rather than lost, and [onKept] hears why.
Future<Uint8List> capBytes(
  Uint8List bytes,
  ImageShrinker shrink, {
  int maxBytes = maxStoredFileBytes,
  void Function(String reason)? onKept,
}) async {
  if (bytes.length <= maxBytes) return bytes;
  String reason;
  try {
    final smaller = await shrink(bytes, maxBytes);
    if (smaller != null && smaller.length <= maxBytes) return smaller;
    reason = smaller == null
        ? 'the shrinker gave nothing back'
        : 'the shrinker gave back ${smaller.length} bytes, still over';
  } on Object catch (e) {
    reason = '$e';
  }
  onKept?.call(reason);
  return bytes;
}

/// A [BlobStore] whose [put] shrinks anything over [maxBytes] first, so no
/// page or cover kartka downloads lands on disk as a file over 10 MB.
class SizeCappedBlobStore implements BlobStore {
  /// Caps writes to [_inner] at [maxBytes] using [_shrink]; [onKept] hears
  /// of every file stored over the cap anyway.
  new(
    this._inner,
    this._shrink, {
    this.maxBytes = maxStoredFileBytes,
    this.onKept,
  });

  final BlobStore _inner;
  final ImageShrinker _shrink;

  /// The cap, in bytes.
  final int maxBytes;

  /// Told of each file stored over the cap.
  final OversizeKept? onKept;

  @override
  Future<void> put(String key, Uint8List bytes) async => await _inner.put(
    key,
    await capBytes(
      bytes,
      _shrink,
      maxBytes: maxBytes,
      onKept: (reason) => onKept?.call(key, bytes, reason),
    ),
  );

  @override
  Future<Uint8List?> get(String key) => _inner.get(key);

  @override
  Future<void> delete(String key) => _inner.delete(key);

  @override
  Future<List<String>> list(String prefix) => _inner.list(prefix);
}
