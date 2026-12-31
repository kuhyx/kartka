import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/translate_refusal.dart';

void main() {
  test('an answer is a page, a refusal or a fault', () {
    final page = Uint8List(3);
    expect(englishPage(200, page), same(page));
    expect(() => englishPage(422, page), throwsA(TranslateRefusal.wordless));
    for (final status in [502, 503, 504]) {
      expect(
        () => englishPage(status, page),
        throwsA(TranslateRefusal.offline),
      );
    }
    expect(() => englishPage(500, page), throwsStateError);
  });

  test('every refusal is one word on the screen', () {
    for (final refusal in TranslateRefusal.values) {
      expect(refusal.word, isNot(contains(' ')));
    }
  });
}
