import 'dart:typed_data';

import 'package:kartka/platform/oversize_report.dart' show sniffFormat;

/// The file name and MIME type a saved page gets: `Ch. 3 - 007.png` for
/// 1-based [page] of [chapter], typed by what [bytes] really are (a source's
/// URL often lies about it, or says nothing).
({String name, String mime}) pageFile({
  required String chapter,
  required int page,
  required Uint8List bytes,
}) {
  // `heif (heic)`: the brand is for error reports only.
  final format = sniffFormat(bytes).split(' ').first;
  final type = format == 'unknown' ? 'jpeg' : format;
  final clean = chapter
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      // A leading dot hides the file.
      .replaceFirst(RegExp(r'^\.+\s*'), '');
  // A name holds 255 bytes, and one character takes up to 4.
  final short = String.fromCharCodes(clean.runes.take(55)).trim();
  final number = '$page'.padLeft(3, '0');
  final extension = type == 'jpeg' ? 'jpg' : type;
  return (
    name: '${short.isEmpty ? 'Chapter' : short} - $number.$extension',
    mime: 'image/$type',
  );
}
