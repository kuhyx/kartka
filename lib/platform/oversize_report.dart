import 'dart:convert';
import 'dart:typed_data';

import 'package:kartka/core/diagnostics/diagnostic_entry.dart';

/// Kind of the report of a file kept over the 10 MB cap (size_cap.dart).
/// It goes up like any failure, so the ingest opens a board ticket and the
/// board fixes the shrinker for that file's case.
const String oversizeKind = 'storage.oversized';

/// The image format [bytes] start with, by magic number; `unknown` when
/// none matches (the report says so, the fix starts there).
String sniffFormat(Uint8List bytes) {
  bool at(int offset, List<int> magic) =>
      bytes.length >= offset + magic.length &&
      [for (var i = 0; i < magic.length; i++) bytes[offset + i] == magic[i]]
          .every((same) => same);
  String ascii(int from, int to) =>
      bytes.length < to ? '' : latin1.decode(bytes.sublist(from, to));
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'jpeg';
  if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'png';
  if (ascii(0, 4) == 'GIF8') return 'gif';
  if (ascii(0, 4) == 'RIFF' && ascii(8, 12) == 'WEBP') return 'webp';
  if (ascii(4, 8) == 'ftyp') {
    final brand = ascii(8, 12);
    if (brand.startsWith('avi')) return 'avif';
    return 'heif ($brand)';
  }
  if (at(0, [0xFF, 0x0A]) || ascii(4, 8) == 'JXL ') return 'jxl';
  if (ascii(0, 2) == 'BM') return 'bmp';
  return 'unknown';
}

/// The error report of [bytes] kept over the cap at [key] because of
/// [reason]. Its stack is where the cap was wired, so every report of one
/// cause shares a signature (sizes and key hashes are masked there).
DiagnosticEntry oversizeEntry({
  required DateTime at,
  required String key,
  required Uint8List bytes,
  required String reason,
}) {
  final mb = (bytes.length / 1000000).toStringAsFixed(1);
  final format = sniffFormat(bytes);
  return DiagnosticEntry.failure(
    at: at,
    kind: oversizeKind,
    error:
        'kept a $format file of $mb MB over the 10 MB cap '
        '(lib/platform/size_cap.dart, ImageShrink.kt): $reason; key $key',
    stack: StackTrace.current,
  );
}
