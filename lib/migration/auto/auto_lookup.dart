import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/migration/same_manga.dart';

/// Lowest title score of a [TitleLookup] answer taken as the entry itself.
const double lookupTitleScore = 0.95;

/// What [lookup] knows of the series named [title]: its best answer, when
/// one of its names is [title] (at [lookupTitleScore]); null when none is,
/// there is no lookup, or it failed. Of answers that tie, the shortest
/// main title wins: the series itself, not its `(Pre-Serialization)` or
/// `(Colored)` version, which carry the same names.
Future<MangaFacts?> lookupFacts(TitleLookup? lookup, String title) async {
  if (lookup == null) return null;
  final List<TitleInfo> answers;
  try {
    answers = await lookup.lookup(title);
  } on Object {
    return null;
  }
  final match = SameManga(MangaFacts(title: title));
  MangaFacts? best;
  var bestScore = 0.0;
  for (final a in answers) {
    final facts = MangaFacts(
      title: a.title,
      altTitles: a.altTitles,
      authors: a.authors,
      description: a.description,
    );
    final score = match.titleScore(facts);
    if (score < lookupTitleScore) continue;
    final better = best == null || score > bestScore + _tie;
    final tie = best != null && (score - bestScore).abs() <= _tie;
    if (better || (tie && facts.title.length < best.title.length)) {
      (best, bestScore) = (facts, score);
    }
  }
  return best;
}

const double _tie = 1e-9;
