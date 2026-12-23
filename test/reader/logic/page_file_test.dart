import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/logic/page_file.dart';

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);

String _name(String chapter, {int page = 7}) =>
    pageFile(chapter: chapter, page: page, bytes: _jpeg).name;

void main() {
  test('the type comes from the bytes', () {
    ({String name, String mime}) of(List<int> b) =>
        pageFile(chapter: 'C', page: 1, bytes: Uint8List.fromList(b));
    expect(of(_jpeg), (name: 'C - 001.jpg', mime: 'image/jpeg'));
    expect(of([0x89, 0x50, 0x4E, 0x47]), (
      name: 'C - 001.png',
      mime: 'image/png',
    ));
    expect(of(latin1.encode('RIFF....WEBP')).mime, 'image/webp');
    expect(of(latin1.encode('....ftypheic')), (
      name: 'C - 001.heif',
      mime: 'image/heif',
    ));
    expect(of([1, 2]).mime, 'image/jpeg');
  });

  test('a chapter name becomes a safe file name', () {
    expect(_name('Ch. 3', page: 12), 'Ch. 3 - 012.jpg');
    expect(_name('Vol 1/2: "Who?"\n'), 'Vol 1 2 Who - 007.jpg');
    expect(_name('...And then'), 'And then - 007.jpg');
    expect(_name(' // '), 'Chapter - 007.jpg');
  });

  test('a long name fits the 255 bytes a file name may have', () {
    expect(utf8.encode(_name('😀' * 300)).length, lessThan(255));
  });
}
