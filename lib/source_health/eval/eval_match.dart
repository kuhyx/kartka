/// Does a source's search hit name the wanted manga? The rules of the
/// former PC check (`tools/source_eval` match.py).
library;

import 'dart:math' as math;

import 'package:kartka/core/models/models.dart';
import 'package:kartka/source_health/fuzzy_match.dart';

/// Least similarity of the same title. Strict on purpose: `Berserk` must
/// not match `Berserk of Gluttony`.
const double sameTitle = 0.9;

final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// [title] without case, accents, punctuation and a leading "the".
String normalizeTitle(String title) {
  final words = foldForSearch(title.replaceAll('&', ' and '))
      .replaceAll(_notWord, ' ')
      .trim();
  return words.startsWith('the ') ? words.substring(4) : words;
}

/// Similarity 0..1 of two normalized titles: twice their longest common
/// subsequence over their lengths.
double titleRatio(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  // The lengths alone rule most pairs out.
  final total = a.length + b.length;
  if (2 * math.min(a.length, b.length) / total < sameTitle) return 0;
  var before = List.filled(b.length + 1, 0);
  for (var i = 0; i < a.length; i++) {
    final row = List.filled(b.length + 1, 0);
    for (var j = 0; j < b.length; j++) {
      row[j + 1] = a.codeUnitAt(i) == b.codeUnitAt(j)
          ? before[j] + 1
          : math.max(before[j + 1], row[j]);
    }
    before = row;
  }
  return 2 * before.last / total;
}

/// The one of [hits] that names the manga called [names] best, if any does.
MangaSummary? bestHit(List<MangaSummary> hits, List<String> names) {
  final known = [for (final n in names) normalizeTitle(n)];
  MangaSummary? best;
  var bestScore = 0.0;
  for (final hit in hits) {
    final title = normalizeTitle(hit.title);
    for (final name in known) {
      final score = titleRatio(title, name);
      if (score >= sameTitle && score > bestScore) {
        best = hit;
        bestScore = score;
      }
    }
  }
  return best;
}
