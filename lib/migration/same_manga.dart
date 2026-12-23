/// Whether a search hit is the same series as a wanted manga: pure, with
/// no UI or source dependency, so duplicate merging can reuse it.
///
/// [SameManga.score] is a weighted mean in [0, 1] of four signals, an
/// unknown one counting as a neutral 0.5:
///
/// - title (weight [titleWeight]): the best [titleSimilarity] between any
///   name of the wanted manga and any name of the hit;
/// - authors (0.2): 1 when some author's name is the same (word order and
///   case aside), 0 when both list authors and none agree;
/// - description (0.25): the overlap coefficient of their content words
///   (|A ∩ B| / min(|A|, |B|), so one source's longer blurb does not dilute
///   it), mapped from 0.15 → 0 to 0.5 → 1; under 0.5 it counts as unknown
///   when the names settle it ([SameManga.sameByName]);
/// - chapters (0.1): the smaller over the larger count, 0.5 or more being
///   plausible (1); against what kuhy has read when the wanted count is
///   unknown.
///
/// So a hit with the right title whose author and description disagree
/// scores 0.55, below an unchecked hit with that title (0.725), and the
/// real one scores near 1.
library;

import 'dart:math' as math;

import 'package:kartka/migration/manga_facts.dart';
import 'package:kartka/source_health/fuzzy_match.dart';

export 'package:kartka/migration/manga_facts.dart';

/// Weight of the title in [SameManga.score].
const double titleWeight = 0.45;
const double _authorWeight = 0.2;
const double _descriptionWeight = 0.25;
const double _chapterWeight = 0.1;
const double _unknown = 0.5;

/// A score from which a hit is shown as a strong match.
const double strongMatch = 0.8;

/// The best score a hit reaches when the wanted manga is known by title
/// (and chapter count) only: an exact title and a plausible count, with
/// authors and description unknown. Automatic migration accepts it.
const double titleOnlyMatch =
    titleWeight +
    _chapterWeight +
    (_authorWeight + _descriptionWeight) * _unknown;

/// A score from which a hit is shown as a fair match.
const double fairMatch = 0.6;

/// Lowest fuzzy score, in both directions, of a close title match.
const double closeTitleScore = 0.7;

final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

String _words(String title) =>
    title.replaceAll('&', ' and ').replaceAll(_punctuation, ' ').trim();

/// How alike titles [a] and [b] are: the Sources search's fuzzy score of
/// each as a query against the other, the lower one (so a title only
/// contained in a longer one does not count); 0 when either misses. 1
/// when they are the same romaji spelled two ways ([romajiKey]).
double titleSimilarity(String a, String b) {
  final x = _words(a);
  final y = _words(b);
  if (x.isEmpty || y.isEmpty) return 0;
  final there = FuzzyQuery(x).score([y], const []) ?? 0;
  final back = FuzzyQuery(y).score([x], const []) ?? 0;
  final fuzzy = math.min(there, back);
  if (fuzzy >= 1) return fuzzy;
  final key = romajiKey(a);
  if (key.isNotEmpty && key == romajiKey(b)) return 1;
  return math.max(fuzzy, _sameWords(a, b));
}

/// [_sameWordsScore] for titles that differ in small words only (`My
/// Dead Husband…` and `Dead Husband…`, `The Wife Whom I…` and `The Wife
/// I…`): the same content words ([_contentWords], numbers kept, so a
/// sequel's `2` counts). It stays under the 0.95 bars of duplicates and
/// lookups, and only authors and a synopsis that agree make such a hit
/// strong.
double _sameWords(String a, String b) {
  final x = _titleWords(a);
  return x.isNotEmpty &&
          x.length == _titleWords(b).length &&
          x.containsAll(_titleWords(b))
      ? _sameWordsScore
      : 0;
}

Set<String> _titleWords(String title) => {
  for (final w in _romaji(title).split(_nonWord))
    if ((w.length >= 3 || _digits.hasMatch(w)) && !_stop.contains(w)) w,
};

final _digits = RegExp(r'^[0-9]+$');
const double _sameWordsScore = 0.9;

/// [text] folded so two romaji spellings of one name meet: lower case,
/// accents and apostrophes gone, long vowels short (`ou`, `oo`, `uu`), the
/// particle `wo` as `o`, `du` as `zu`, `cch` and `tch` as `ch` (an address
/// has `kawachatta` for `Kawacchatta`). Then spaces and punctuation go, so
/// `Fujiyamasan` meets `Fujiyama-san` and `Shimatsuya Souji` meets
/// `Shimatsuya Soji`.
String romajiKey(String text) => _romaji(text).replaceAll(_nonWord, '');

final _apostrophe = RegExp("['\u2019`]");
final _particleWo = RegExp(r'\bwo\b');
final _nonWord = RegExp('[^a-z0-9]+');

String _romaji(String text) =>
    foldForSearch(text)
        .replaceAll(_apostrophe, '')
        .replaceAll(_particleWo, 'o')
        .replaceAll('ou', 'o')
        .replaceAll('oo', 'o')
        .replaceAll('uu', 'u')
        .replaceAll('du', 'zu')
        .replaceAll('cch', 'ch')
        .replaceAll('tch', 'ch');

/// Scores hits against [wanted].
class SameManga {
  /// A matcher for [wanted].
  const new(this.wanted);

  /// The manga looked for.
  final MangaFacts wanted;

  /// The best similarity between a name of [wanted] and one of [hit].
  double titleScore(MangaFacts hit) {
    var best = 0.0;
    for (final a in wanted.names) {
      for (final b in hit.names) {
        best = math.max(best, titleSimilarity(a, b));
      }
    }
    return best;
  }

  /// 1 when an author agrees, 0 when none does; null when either has none.
  double? authorScore(MangaFacts hit) {
    final a = wanted.authors.map(_nameWords).where((w) => w.isNotEmpty);
    final b = hit.authors.map(_nameWords).where((w) => w.isNotEmpty).toList();
    if (a.isEmpty || b.isEmpty) return null;
    for (final x in a) {
      for (final y in b) {
        if (x.containsAll(y) || y.containsAll(x)) return 1;
      }
    }
    return 0;
  }

  /// The mapped word overlap of the descriptions; null when either has
  /// fewer than [_minWords] content words.
  double? descriptionScore(MangaFacts hit) {
    final a = _contentWords(wanted.description);
    final b = _contentWords(hit.description);
    if (a.length < _minWords || b.length < _minWords) return null;
    final overlap = a.intersection(b).length / math.min(a.length, b.length);
    return ((overlap - 0.15) / 0.35).clamp(0, 1).toDouble();
  }

  /// How plausible the hit's chapter count is; null when unknown.
  double? chapterScore(MangaFacts hit) {
    final count = hit.chapters;
    if (count == null) return null;
    if (count == 0) return 0;
    if (wanted.chapters case final n? when n > 0) {
      return (math.min(n, count) / math.max(n, count) / 0.5).clamp(0, 1);
    }
    // An extra (3.1) read counts as its whole chapter (3).
    if (wanted.readChapter case final read? when read > 0) {
      return (count / math.max(1, read.floor())).clamp(0, 1).toDouble();
    }
    return null;
  }

  /// Whether the names alone tell that [hit] is [wanted], so a synopsis in
  /// other words is no sign against it: the exact title with the same author,
  /// or, with an author unknown, an exact title of [_longTitle] words or more.
  bool sameByName(MangaFacts hit) => switch (authorScore(hit)) {
    1 => titleScore(hit) >= 1,
    null => wanted.names.any(
      (a) =>
          _titleWords(a).length >= _longTitle &&
          hit.names.any((b) => titleSimilarity(a, b) >= 1),
    ),
    _ => false,
  };

  /// How sure it is that [hit] is [wanted], in [0, 1].
  double score(MangaFacts hit) {
    var synopsis = descriptionScore(hit) ?? _unknown;
    if (synopsis < _unknown && sameByName(hit)) synopsis = _unknown;
    return titleWeight * titleScore(hit) +
        _authorWeight * (authorScore(hit) ?? _unknown) +
        _descriptionWeight * synopsis +
        _chapterWeight * (chapterScore(hit) ?? _unknown);
  }
}

const _longTitle = 6;

const _minWords = 6;

/// The words of a person's [name], romaji folded, notes in brackets
/// dropped: `Amu (II)` and `Amu (Manga Artist)` are both `amu`.
Set<String> _nameWords(String name) =>
    _romaji(name.replaceAll(_bracketed, ' '))
        .split(_nonWord)
        .where((w) => w.isNotEmpty)
        .toSet();

final _bracketed = RegExp(r'\([^)]*\)|\[[^\]]*\]');

const _stop = {
  'the', 'and', 'for', 'with', 'who', 'whom', 'his', 'her', 'their', 'they', //
  'she', 'him', 'them', 'that', 'this', 'from', 'into', 'are', 'was', 'were',
  'has', 'have', 'had', 'but', 'not', 'can', 'will', 'one', 'all', 'its',
  'out', 'when', 'what', 'which', 'there', 'then', 'than', 'been', 'also',
  'read', 'online', 'manga', 'chapter', 'chapters', 'free',
};

Set<String> _contentWords(String? text) => {
  if (text != null)
    for (final w in foldForSearch(text).split(RegExp('[^a-z0-9]+')))
      if (w.length >= 3 && !_stop.contains(w)) w,
};
