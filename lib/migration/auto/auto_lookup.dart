import 'dart:math' as math;

import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/migration/same_manga.dart';

/// Lowest title score of a [TitleLookup] answer taken as the entry itself.
const double lookupTitleScore = 0.95;

/// What [lookup] knows of the series named [title]: its best answer, when
/// one of its names is [title] (at [lookupTitleScore]); null when none is,
/// there is no lookup, or it failed. [others] are more names of the same
/// series (`addressNames`): asked when no answer to [title] has them too.
///
/// The best answer has the most of these names, then the longest of them
/// (many series are a "Graduation"), then the closest spelling. Of answers
/// that tie, the shortest main title wins: the series itself, not its
/// `(Pre-Serialization)` or `(Colored)` version, which carry the same names.
Future<MangaFacts?> lookupFacts(
  TitleLookup? lookup,
  String title, {
  List<String> others = const [],
}) async {
  if (lookup == null) return null;
  final wanted = <String>[title];
  for (final other in others) {
    if (wanted.every((w) => titleSimilarity(w, other) < lookupTitleScore)) {
      wanted.add(other);
    }
  }
  _Answer? best;
  for (final name in wanted) {
    final List<TitleInfo> answers;
    try {
      answers = await lookup.lookup(name);
    } on Object {
      continue;
    }
    for (final a in answers) {
      final answer = _Answer.of(a, wanted);
      if (answer.has > 0 && (best == null || answer.beats(best))) best = answer;
    }
    if (best?.has == wanted.length) break;
  }
  return best?.facts;
}

/// One answer against the wanted names: how many it [has], the length of
/// the [longest] of these, and its best [score].
class _Answer {
  const new(this.facts, this.has, this.longest, this.score);

  factory of(TitleInfo info, List<String> wanted) {
    final facts = MangaFacts(
      title: info.title,
      altTitles: info.altTitles,
      authors: info.authors,
      description: info.description,
    );
    var (has, longest, score) = (0, 0, 0.0);
    for (final name in wanted) {
      final s = SameManga(MangaFacts(title: name)).titleScore(facts);
      if (s < lookupTitleScore) continue;
      has++;
      longest = math.max(longest, name.length);
      score = math.max(score, s);
    }
    return _Answer(facts, has, longest, score);
  }

  final MangaFacts facts;
  final int has;
  final int longest;
  final double score;

  bool beats(_Answer other) {
    if (has != other.has) return has > other.has;
    if (longest != other.longest) return longest > other.longest;
    if ((score - other.score).abs() > _tie) return score > other.score;
    return facts.title.length < other.facts.title.length;
  }
}

const double _tie = 1e-9;
