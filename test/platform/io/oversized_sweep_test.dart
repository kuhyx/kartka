import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/io/oversized_sweep.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('oversized'));
  tearDown(() => dir.deleteSync(recursive: true));

  File write(String rel, int size) => File('${dir.path}/$rel')
    ..createSync(recursive: true)
    ..writeAsBytesSync(Uint8List(size));

  Future<Uint8List?> halve(Uint8List b, int max) async =>
      b.first == 7 ? null : Uint8List(b.length ~/ 2);

  test('finds files over the cap in every root, skipping .tmp', () async {
    write('a/pages/0', 20);
    write('a/pages/1', 5);
    write('a/pages/2.tmp', 50);
    write('b/cover', 11);
    final found = await findOversizedFiles([
      '${dir.path}/a',
      '${dir.path}/b',
      '${dir.path}/missing',
    ], maxBytes: 10);
    expect(found, ['${dir.path}/a/pages/0', '${dir.path}/b/cover']);
  });

  test('shrinks what it can and reports what it cannot', () async {
    final big = write('pages/0', 16);
    final odd = write('pages/1', 16)..writeAsBytesSync(Uint8List(16)..[0] = 7);
    final small = write('pages/2', 4);
    final report = await shrinkOversizedFiles([dir.path], halve, maxBytes: 10);
    expect(big.lengthSync(), 8);
    expect(odd.lengthSync(), 16);
    expect(small.lengthSync(), 4);
    expect(File('${big.path}.tmp').existsSync(), isFalse);
    expect(jsonDecode(report.toJson()), {
      'found': 2,
      'shrunk': 1,
      'left': [odd.path],
    });
  });

  test('runs once: the done marker skips later launches', () async {
    final page = write('blobs/0', 11 * 1000 * 1000);
    final done = File('${dir.path}/done');
    final report = File('${dir.path}/ext/diagnostics/sweep.json');
    Future<void> sweep() => sweepOversizedOnce(
      roots: ['${dir.path}/blobs'],
      shrink: halve,
      done: done,
      report: report,
    );
    await sweep();
    expect(page.lengthSync(), 5500000);
    expect(done.existsSync(), isTrue);
    expect(jsonDecode(report.readAsStringSync()), containsPair('shrunk', 1));
    write('blobs/1', 11 * 1000 * 1000);
    report.deleteSync();
    await sweep();
    expect(report.existsSync(), isFalse);
  });
}
