import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/migration/same_manga.dart';

/// Lowest title score of a [TitleLookup] answer taken as the entry itself.
const double lookupTitleScore = 0.95;

/// What [lookup] knows of the series named [title]: its best answer, when
/// one of its names is [title] (at [lookupTitleScore]); null when none is,
/// there is no lookup, or it failed.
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
  var bestScore = lookupTitleScore;
  for (final a in answers) {
    final facts = MangaFacts(
      title: a.title,
      altTitles: a.altTitles,
      authors: a.authors,
      description: a.description,
    );
    final score = match.titleScore(facts);
    if (score >= bestScore) {
      (best, bestScore) = (facts, score + 1e-9);
    }
  }
  return best;
}
