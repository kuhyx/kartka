import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/source_health/eval/eval_match.dart';
import 'package:kartka/source_health/eval/eval_titles.dart';

MangaSummary _hit(String title) =>
    MangaSummary(sourceId: 's', url: '/$title', title: title);

void main() {
  test('case, accents, punctuation and a leading "the" do not count', () {
    expect(normalizeTitle('The Promised  Neverland!'), 'promised neverland');
    expect(normalizeTitle('Pokémon & Friends'), 'pokemon and friends');
    expect(normalizeTitle('呪術廻戦'), '呪術廻戦');
  });

  test('similarity is 1 for the same, 0 without text or far apart', () {
    expect(titleRatio('berserk', 'berserk'), 1);
    expect(titleRatio('', 'berserk'), 0);
    expect(titleRatio('berserk', 'berserk of gluttony'), 0);
    expect(titleRatio('one punch man', 'onepunch man'), closeTo(.96, .001));
    expect(titleRatio('abcdefghij', 'jihgfedcba'), lessThan(sameTitle));
  });

  test('the best hit wins; another manga is no hit', () {
    final hits = [
      _hit('Berserk of Gluttony'),
      _hit('Berserkk'),
      _hit('BERSERK'),
    ];
    expect(bestHit(hits, ['Berserk'])!.title, 'BERSERK');
    expect(bestHit(hits, ['Naruto', 'Berserk'])!.title, 'BERSERK');
    expect(bestHit([hits.first], ['Berserk']), isNull);
    expect(bestHit(const [], ['Berserk']), isNull);
  });

  test('a title is searched by two names at most, ja sources by the '
      'Japanese one first', () {
    const title = EvalTitle(
      key: 'anilist:1',
      chapters: 3,
      native: '呪術廻戦',
      titles: ['Jujutsu Kaisen', 'JUJUTSU KAISEN!', 'Sorcery'],
    );
    expect(title.queries('en'), ['Jujutsu Kaisen']);
    expect(title.queries('ja'), ['呪術廻戦', 'Jujutsu Kaisen']);
    expect(title.names('all'), title.titles);
    expect(title.names('ja').first, '呪術廻戦');
  });

  test('the bundled list has 40 usable titles', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final titles = await loadEvalTitles();
    expect(titles, hasLength(40));
    expect({for (final t in titles) t.key}, hasLength(40));
    for (final t in titles) {
      expect(t.chapters, greaterThan(0), reason: t.key);
      expect(t.titles, isNotEmpty, reason: t.key);
      expect(t.native, isNotEmpty, reason: t.key);
    }
  });
}
