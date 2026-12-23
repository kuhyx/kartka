import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/stand_in/same_chapter.dart';

List<ChapterInfo> _list(String site, List<double> numbers) => [
  for (final n in numbers)
    ChapterInfo(url: '/$site/chapter-$n', name: '$n', number: n),
];

void main() {
  List<String> find(double wanted, List<double> own, List<double> theirs) =>
      sameChapter(
        '/own/chapter-$wanted',
        _list('own', own),
        _list('x', theirs),
      );

  test('a part has another number where both sites have as many', () {
    expect(find(6.1, [5, 6, 6.1, 7], [5, 6, 6.5, 7]), ['/x/chapter-6.5']);
    expect(find(13.2, [13.1, 13.2], [13.3, 13.4]), ['/x/chapter-13.4']);
  });

  test('a saved position of an Android extension has a clean number', () {
    const saved = 6.099999904632568;
    final list = _list('x', [6, 6.1]);
    expect(sameChapter('/m/9', const [], list, number: saved), [
      '/x/chapter-6.1',
    ]);
  });

  test('a part is in the whole chapter of a site that does not split it', () {
    expect(find(47.2, [46, 47.1, 47.2], [46, 47]), ['/x/chapter-47.0']);
  });

  test('a part the other site lacks is no other chapter', () {
    expect(find(47.2, [47, 47.2], [46, 47]), isEmpty);
    expect(find(6.1, [6, 6.1], [6, 6.5, 6.8]), isEmpty);
    expect(find(13, [13], [12, 13.5]), isEmpty);
    expect(find(237, [236, 237], [198, 199]), isEmpty);
    expect(find(200.5, const [], [200]), isEmpty);
  });

  test('numbersNear: the closest ones in order', () {
    expect(
      numbersNear(47.2, _list('x', [1, 2, 45, 47.5, 46, 47, 44, 47])),
      '44 45 46 47 47.5',
    );
    expect(numbersNear(null, _list('x', [3, 1])), '1 3');
    expect(numbersNear(1, const []), 'none');
  });
}
