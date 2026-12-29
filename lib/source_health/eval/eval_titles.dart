import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:kartka/source_health/eval/eval_match.dart';

/// The bundled titles every source is asked for: 40 Japanese manga with a
/// known chapter count, the ten most popular first (docs/DOCS-source-eval).
const evalTitlesAsset = 'assets/source_eval/titles.json';

/// One manga a source is asked for.
class EvalTitle {
  /// Creates the title.
  const new({
    required this.key,
    required this.chapters,
    required this.native,
    required this.titles,
  });

  /// Reads one entry of [evalTitlesAsset].
  factory fromJson(Map<String, Object?> m) => EvalTitle(
    key: m['key']! as String,
    chapters: m['chapters']! as int,
    native: m['native']! as String,
    titles: [...(m['titles']! as List<Object?>).cast<String>()],
  );

  /// Stable id (`anilist:<id>`).
  final String key;

  /// How many chapters the manga has.
  final int chapters;

  /// The Japanese title.
  final String native;

  /// Latin titles, the main one first.
  final List<String> titles;

  /// What a source in [lang] may call it.
  List<String> names(String lang) =>
      lang == 'ja' ? [native, ...titles] : titles;

  /// The searches to try in turn on a source in [lang]: two at most, and
  /// never the same text twice.
  List<String> queries(String lang) {
    final seen = <String>{};
    return [
      for (final n in names(lang).take(2))
        if (seen.add(normalizeTitle(n))) n,
    ];
  }
}

/// Parses the text of [evalTitlesAsset].
List<EvalTitle> parseEvalTitles(String json) => [
  for (final e in jsonDecode(json) as List<Object?>)
    EvalTitle.fromJson((e! as Map).cast()),
];

/// Loads [evalTitlesAsset].
Future<List<EvalTitle>> loadEvalTitles() async =>
    parseEvalTitles(await rootBundle.loadString(evalTitlesAsset));
