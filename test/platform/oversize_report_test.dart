import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/platform/oversize_report.dart';

Uint8List _head(List<int> head) =>
    Uint8List.fromList([...head, ...List.filled(16, 0)]);

Uint8List _ascii(String head) => _head(latin1.encode(head));

void main() {
  test('sniffFormat names each format by its magic number', () {
    expect(sniffFormat(_head([0xFF, 0xD8, 0xFF, 0xE0])), 'jpeg');
    expect(sniffFormat(_head([0x89, 0x50, 0x4E, 0x47])), 'png');
    expect(sniffFormat(_ascii('GIF89a')), 'gif');
    expect(sniffFormat(_ascii('RIFF\x00\x00\x00\x00WEBPVP8 ')), 'webp');
    expect(sniffFormat(_ascii('\x00\x00\x00\x1cftypavif')), 'avif');
    expect(sniffFormat(_ascii('\x00\x00\x00\x1cftypheic')), 'heif (heic)');
    expect(sniffFormat(_head([0xFF, 0x0A])), 'jxl');
    expect(sniffFormat(_ascii('\x00\x00\x00\x0cJXL \r\n')), 'jxl');
    expect(sniffFormat(_ascii('BM')), 'bmp');
    expect(sniffFormat(_ascii('PK\x03\x04')), 'unknown');
    expect(sniffFormat(Uint8List(0)), 'unknown');
  });

  test('a kept-oversized entry goes up, naming format, size and cause', () {
    final entry = oversizeEntry(
      at: DateTime.utc(2026, 12, 20),
      key: 'downloads/ab12cd34ef/0099aabbcc/0003',
      bytes: Uint8List.fromList([
        ...latin1.encode('\x00\x00\x00\x1cftypavif'),
        ...Uint8List(12345678),
      ]),
      reason:
          'PlatformException(cannot_shrink, Android BitmapFactory '
          'cannot read this format, null, null)',
    );
    expect(entry.kind, oversizeKind);
    expect(entry.error, startsWith('kept a avif file of 12.3 MB over'));
    expect(entry.error, contains('cannot read this format'));
    expect(entry.error, endsWith('key downloads/ab12cd34ef/0099aabbcc/0003'));
    expect(entry.stack.first, contains('oversize_report.dart'));
    expect(isUploadedEntry(entry), isTrue);
  });
}
