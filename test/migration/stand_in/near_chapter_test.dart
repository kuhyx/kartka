import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/migration/stand_in/near_chapter.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';

import '../fakes.dart';

void main() {
  double? near(double wanted, List<num> list) =>
      nearNumber(wanted, chaptersOf('/x', list));

  test('the nearest part of the same whole chapter', () {
    expect(near(200.5, [199, 200, 201]), 200);
    expect(near(13.8, [13, 13.5, 13.9, 14]), 13.9);
    expect(near(47.2, [46, 48]), isNull);
    expect(near(237, [198, 199]), isNull);
    expect(near(1, const []), isNull);
  });

  test('chapter 0 is the first of a site that counts from 1', () {
    expect(near(0, [2, 1]), 1);
    expect(near(0, [0.5, 1]), 0.5);
    expect(near(0, [46, 45]), isNull, reason: 'its first ones are missing');
    expect(near(0, const []), isNull);
  });

  test('NearChapters gives the nearest first, each manga once', () {
    StandIn on(String id, List<num> list) => (
      source: ScriptedSource(id),
      mangaUrl: '$id/m',
      chapters: chaptersOf('$id/m', list),
    );
    final met = NearChapters()
      ..add(on('far', [47]), 47.2)
      ..add(on('none', [1]), 47.2)
      ..add(on('close', [47.1, 47.1]), 47.2)
      ..add(on('far', [47]), 47.2)
      ..add(on('unknown', [47]), null);
    final best = met.best(3);
    expect(best.map((n) => n.found.source.ref.id), ['close', 'far']);
    expect(best.first.urls, hasLength(2));
    expect(
      best.last.note,
      'No site this device reaches has chapter 47.2. '
      'This is chapter 47 from ${best.last.found.source.ref.name}.',
    );
    expect(met.best(1), hasLength(1));
  });
}
