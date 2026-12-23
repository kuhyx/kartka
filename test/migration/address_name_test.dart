import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/migration/address_name.dart';

void main() {
  test('the name in an address, first without a doubled last letter', () {
    expect(addressNames('/title/abc12-lunch-zakee'), [
      'lunch zake',
      'lunch zakee',
    ]);
    expect(addressNames('/title/3pl79-little-yuu-kun-and-big-kana-chan'), [
      'little yuu kun and big kana chan',
    ]);
    expect(addressNames('/manga/7Hx/one-room-angel'), ['one room angel']);
  });

  test('none in an address of ids only', () {
    expect(
      addressNames('/manga/375d7360-b6ec-4665-bd69-e529c4f81fb7'),
      isEmpty,
    );
    expect(addressNames('LupN'), isEmpty);
  });
}
