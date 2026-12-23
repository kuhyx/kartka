import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/same_manga.dart';

const _knight =
    'A young knight sworn to the frozen kingdom befriends an emperor '
    'penguin who can talk. Together they cross the ice sheet to stop the '
    'sorcerer who stole the midnight sun from the capital.';

const _cook =
    'Penguin chef Knight runs a tiny ramen stall in Osaka and dreams of '
    'winning the national noodle championship against his rival bakery.';

void main() {
  const wanted = MangaFacts(
    title: 'Knight and Penguin',
    authors: ['Sato Kenji'],
    description: _knight,
    chapters: 40,
  );
  const match = SameManga(wanted);

  group('titles', () {
    test('exact, punctuation and & aside, or through an alt title', () {
      expect(
        match.titleScore(const MangaFacts(title: 'knight AND penguin')),
        1,
      );
      expect(match.titleScore(const MangaFacts(title: 'Knight & Penguin!')), 1);
      expect(
        match.titleScore(
          const MangaFacts(
            title: 'Kishi to Pengin',
            altTitles: ['Knight and Penguin'],
          ),
        ),
        1,
      );
      expect(match.titleScore(const MangaFacts(title: 'Penguin Highway')), 0);
    });

    test('two romaji spellings of one title are the same', () {
      for (final (a, b) in [
        ('Shimatsuya Souji', 'Shimatsuya Soji'),
        ('Fujiyamasan wa Shishunki', 'Fujiyama-san wa Shishunki'),
        ('Konya Bokura wa Otomari wo Suru', "Kon'ya Bokura wa Otomari o Suru"),
        ('Secchan', 'Setchan'),
        (
          '20 nen de iroiro kawachatta hero to shounen',
          '20-nen de Iroiro Kawacchatta Hero to Shounen',
        ),
        (
          'Aeon Mall de Gacha Gacha Shiteru Ko',
          'Aeon Mall de Gachagachashiteru Ko',
        ),
      ]) {
        expect(titleSimilarity(a, b), 1, reason: '$a / $b');
      }
      expect(titleSimilarity('Lunch Zake', 'Lunch Sake'), lessThan(1));
      expect(titleSimilarity('Kanojo x Kanojo', 'Kano x Kano'), lessThan(0.7));
      expect(titleSimilarity('騎士', 'ペンギン'), 0);
    });

    test('a title one word short of the other is close, not the same', () {
      final short = titleSimilarity(
        "My Dead Husband Won't Stop Bugging Me",
        "Dead Husband Won't Stop Bugging Me",
      );
      expect(short, 0.9);
      expect(
        titleSimilarity(
          'The Wife Whom I Loved Dearly',
          'The Wife I Loved Dearly',
        ),
        allOf(greaterThan(0.7), lessThan(0.95)),
      );
      // A sequel or a side story shares too few words.
      expect(titleSimilarity('Knight and Penguin', 'Knight and Penguin 2'), 0);
      expect(
        titleSimilarity('Knight and Penguin', 'Knight and Penguin Gaiden'),
        0,
      );
      expect(
        titleSimilarity(
          'Sasha and Her Otaku Classmate',
          'Sasha-chan and Her Classmate Otaku-kun',
        ),
        lessThan(0.5),
      );
    });
  });

  test('authors match in either name order, else disagree', () {
    expect(
      match.authorScore(const MangaFacts(title: 'x', authors: ['KENJI Sato'])),
      1,
    );
    expect(
      match.authorScore(const MangaFacts(title: 'x', authors: ['Mori Aya'])),
      0,
    );
    expect(match.authorScore(const MangaFacts(title: 'x')), isNull);
  });

  test('authors match across romaji spellings and bracketed notes', () {
    double? score(String a, String b) =>
        SameManga(MangaFacts(title: 'x', authors: [a]))
            .authorScore(MangaFacts(title: 'x', authors: [b]));
    expect(score('Sato Shouki', 'Satou Shouki'), 1);
    expect(score('Izumi Kirihara', 'Kirihara Idumi'), 1);
    expect(score('OOSAWA Amane', 'Osawa Amane'), 1);
    expect(score('Amu (II)', 'Amu (あむ) (Manga Artist)'), 1);
    expect(score('Amu (II)', 'Mori Aya'), 0);
  });

  test('descriptions: shared words count, unrelated ones do not', () {
    final same = match.descriptionScore(
      const MangaFacts(title: 'x', description: 'Read online! $_knight'),
    );
    expect(same, 1);
    expect(
      match.descriptionScore(const MangaFacts(title: 'x', description: _cook)),
      0,
    );
    expect(
      match.descriptionScore(const MangaFacts(title: 'x', description: 'Hi')),
      isNull,
    );
  });

  test('names that settle it: a synopsis in other words is no sign', () {
    const other = MangaFacts(
      title: 'Knight and Penguin',
      authors: ['Kenji Sato'],
      description: _cook,
      chapters: 40,
    );
    expect(match.sameByName(other), isTrue);
    expect(match.score(other), closeTo(0.875, 1e-9));
    const alike = MangaFacts(title: 'Knight Penguin', authors: ['Kenji Sato']);
    expect(match.sameByName(alike), isFalse);
    // No author, but a title too long to be two manga's.
    const title =
        'Otaku tomodachi ga aru hi totsuzen otaku ni yasashii gyaru ni natta';
    const long = SameManga(
      MangaFacts(title: title, description: _knight, chapters: 1),
    );
    const hit = MangaFacts(title: title, description: _cook, chapters: 1);
    expect(long.score(hit), closeTo(titleOnlyMatch, 1e-9));
    const short = MangaFacts(title: 'Knight and Penguin', description: _cook);
    expect(match.sameByName(short), isFalse);
    expect(
      long.sameByName(const MangaFacts(title: 'Another title altogether')),
      isFalse,
    );
  });

  test('chapter counts: far fewer than kuhy has is implausible', () {
    expect(match.chapterScore(const MangaFacts(title: 'x', chapters: 38)), 1);
    expect(
      match.chapterScore(const MangaFacts(title: 'x', chapters: 4)),
      lessThan(0.3),
    );
    expect(match.chapterScore(const MangaFacts(title: 'x', chapters: 0)), 0);
    const read = SameManga(MangaFacts(title: 'x', readChapter: 150));
    expect(read.chapterScore(const MangaFacts(title: 'x', chapters: 160)), 1);
    expect(
      read.chapterScore(const MangaFacts(title: 'x', chapters: 12)),
      lessThan(0.1),
    );
    const extra = SameManga(MangaFacts(title: 'x', readChapter: 3.1));
    expect(extra.chapterScore(const MangaFacts(title: 'x', chapters: 3)), 1);
    expect(
      const SameManga(MangaFacts(title: 'x'))
          .chapterScore(const MangaFacts(title: 'x', chapters: 3)),
      isNull,
    );
  });

  test('the same title by another author about something else ranks below '
      'the real one, and below a hit not checked yet', () {
    const wrong = MangaFacts(
      title: 'Knight and Penguin',
      authors: ['Mori Aya'],
      description: _cook,
      chapters: 41,
    );
    const right = MangaFacts(
      title: 'Knight & Penguin',
      authors: ['Kenji Sato'],
      description: _knight,
      chapters: 39,
    );
    const unchecked = MangaFacts(title: 'Knight and Penguin');
    expect(match.score(right), greaterThan(match.score(unchecked)));
    expect(match.score(unchecked), greaterThan(match.score(wrong)));
    expect(match.score(right), greaterThan(0.9));
    expect(match.score(wrong), lessThan(strongMatch));
  });

  test('a reference with nothing but a title stays neutral', () {
    const bare = SameManga(MangaFacts(title: 'Knight and Penguin'));
    final s = bare.score(
      const MangaFacts(title: 'Knight and Penguin', authors: ['Mori Aya']),
    );
    expect(s, closeTo(titleWeight + (1 - titleWeight) / 2, 1e-9));
  });

  test('MangaFacts.of reads details and the alt titles in a description', () {
    final facts = MangaFacts.of(
      const MangaDetails(
        sourceId: 's',
        url: '/k',
        title: 'Kishi to Pengin',
        authors: ['Sato Kenji'],
        description:
            '$_knight\n\nAlternative Titles: Knight and Penguin; 騎士とペンギン, '
            'Le Chevalier et le Pingouin',
      ),
      chapters: 7,
    );
    expect(facts.altTitles, [
      'Knight and Penguin',
      '騎士とペンギン',
      'Le Chevalier et le Pingouin',
    ]);
    expect(facts.chapters, 7);
    expect(facts.authors, ['Sato Kenji']);
  });

  test('altTitlesIn reads several label styles and bullet lists', () {
    expect(altTitlesIn(null), isEmpty);
    expect(altTitlesIn('Associated Names: A / B | C'), ['A', 'B', 'C']);
    expect(altTitlesIn('Also known as: Kn&P'), ['Kn&P']);
    expect(altTitlesIn('Alt name(s):\n- One\n• Two\n\nStory text'), [
      'One',
      'Two',
    ]);
    expect(altTitlesIn('Just a story: with a colon.'), isEmpty);
  });
}
