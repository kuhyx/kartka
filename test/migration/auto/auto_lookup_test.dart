import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/migration/auto/auto_lookup.dart';
import 'package:kartka/migration/same_manga.dart';

class _Lookup implements TitleLookup {
  new(this.answers, {this.fail = false});

  final List<TitleInfo> answers;
  final bool fail;

  @override
  Future<List<TitleInfo>> lookup(String title) async =>
      fail ? throw StateError('down') : answers;
}

/// Answers each name with its own list, and keeps what was asked.
class _ByName implements TitleLookup {
  new(this.answers);

  final Map<String, List<TitleInfo>> answers;
  final List<String> asked = [];

  @override
  Future<List<TitleInfo>> lookup(String title) async {
    asked.add(title);
    return answers[title] ?? const [];
  }
}

TitleInfo _info(String title, [List<String> alts = const []]) => (
  title: title,
  altTitles: alts,
  authors: const ['Kashiwai'],
  description: null,
  coverUrl: null,
);

void main() {
  test('takes the answer one of whose names is the title', () async {
    final got = await lookupFacts(
      _Lookup([
        _info('Gintama dj - Kazemachi'),
        _info('In a Windy Town', ['Kazemachi no Futari']),
      ]),
      'Kazemachi no Futari',
    );
    expect(got!.title, 'In a Windy Town');
    expect(got.authors, ['Kashiwai']);
  });

  test('of answers with the same name, the series beats its version', () async {
    final got = await lookupFacts(
      _Lookup([
        _info('Tonight, We Are Having a Sleepover (Pre-Serialization)', [
          "Kon'ya Bokura wa Otomari o Suru",
        ]),
        _info('Tonight, We Are Having a Sleepover', [
          "Kon'ya Bokura wa Otomari o Suru",
        ]),
      ]),
      'Konya Bokura wa Otomari wo Suru',
    );
    expect(got!.title, 'Tonight, We Are Having a Sleepover');
  });

  test("the address's name finds what the title does not", () async {
    final lookup = _ByName({
      'Height Difference': [
        _info('Height Difference', ['Shinchousa']),
      ],
      'little yuu kun and big kana chan': [
        _info('Little Yuu-kun and Big Kana-chan'),
      ],
    });
    final got = await lookupFacts(
      lookup,
      'Height Difference',
      others: ['little yuu kun and big kana chan', 'height difference'],
    );
    // Each has one of the names: the longer one says more.
    expect(got!.title, 'Little Yuu-kun and Big Kana-chan');
    expect(lookup.asked, [
      'Height Difference',
      'little yuu kun and big kana chan',
    ]);
  });

  test('an answer with every name ends the search', () async {
    final lookup = _ByName({
      'Graduation': [
        _info('Graduation'),
        _info('Sotsugyou no Hi', ['Graduation']),
      ],
    });
    final got = await lookupFacts(
      lookup,
      'Graduation',
      others: ['sotsugyou no hi'],
    );
    expect(got!.title, 'Sotsugyou no Hi');
    expect(lookup.asked, ['Graduation']);
  });

  test('of names equally long, the closest spelling wins', () async {
    final got = await lookupFacts(
      _Lookup([
        _info('Abcdefghijklmnopqrstuvwxyz Abcdefghijklmnopqrstuvwxyy'),
        _info('Abcdefghijklmnopqrstuvwxyz Abcdefghijklmnopqrstuvwxyz Too', [
          'Abcdefghijklmnopqrstuvwxyz Abcdefghijklmnopqrstuvwxyz',
        ]),
      ]),
      'Abcdefghijklmnopqrstuvwxyz Abcdefghijklmnopqrstuvwxyz',
    );
    expect(got!.title, endsWith('Too'));
  });

  test('null without a lookup, on a failure or with no name match', () async {
    expect(await lookupFacts(null, 'A'), isNull);
    expect(await lookupFacts(_Lookup([_info('A')], fail: true), 'A'), isNull);
    expect(await lookupFacts(_Lookup([_info('Other Story')]), 'A'), isNull);
  });

  test('withKnown adds names and fills only the missing facts', () {
    const known = MangaFacts(
      title: 'In a Windy Town',
      altTitles: ['Kazemachi no Futari', 'Kaze Machi'],
      authors: ['Kashiwai'],
      description: 'A painter.',
    );
    final bare = const MangaFacts(title: 'Kazemachi no Futari')
        .withKnown(known);
    expect(bare.names, [
      'Kazemachi no Futari',
      'In a Windy Town',
      'Kaze Machi',
    ]);
    expect([...bare.authors, ?bare.description], ['Kashiwai', 'A painter.']);
    final own = const MangaFacts(
      title: 'K',
      authors: ['Own'],
      description: 'Own.',
    ).withKnown(known);
    expect([...own.authors, ?own.description], ['Own', 'Own.']);
  });
}
