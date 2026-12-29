import 'dart:math' as math;

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/source_health/eval/eval_calls.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_match.dart';
import 'package:kartka/source_health/eval/eval_record.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/eval/eval_titles.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/thresholds.dart';

/// Checks one source: searches it for every title, reads the chapter lists
/// of those it has, and loads a few pages.
class SourceMeasurer {
  /// Creates the measurer.
  const new({
    required this.titles,
    required this.gate,
    required this.imageWidth,
    this.now = DateTime.now,
    this.gap = const Duration(milliseconds: 350),
  });

  /// After this many titles a source with [poorTitles] or fewer complete
  /// ones is done: it scores 0.6 at most, below every bar.
  static const firstTitles = 10;

  /// See [firstTitles].
  static const poorTitles = 2;

  /// A source that fails this often in a row is not asked any more.
  static const giveUpAfter = 8;

  /// Chapters whose pages are loaded, and the pages of each.
  static const sampledChapters = 6;

  /// See [sampledChapters].
  static const sampledPages = 2;

  /// What to look for.
  final List<EvalTitle> titles;

  /// Holds every request while the app has something better to do.
  final EvalGate gate;

  /// Loads a page image and tells its width.
  final Future<int> Function(PageRef page) imageWidth;

  /// The clock.
  final DateTime Function() now;

  /// See [EvalCalls.gap].
  final Duration gap;

  /// Checks [source]; [known] names it (id, language, package).
  Future<SourceSample> measure(
    MangaSource source,
    SourceHealthRecord known,
  ) async {
    final calls = EvalCalls(gate, gap: gap);
    final found = <String>{};
    final ratios = <double>[];
    final read = <(String, List<ChapterInfo>)>[];
    int complete() =>
        ratios.where((r) => r >= HealthThresholds.completeChapterRatio).length;
    var asked = 0;
    for (final title in titles) {
      if (calls.isDead || calls.failedInRow >= giveUpAfter) break;
      if (asked == firstTitles &&
          known.origin != 'native' &&
          complete() <= poorTitles) {
        break;
      }
      asked++;
      final hit = await _find(source, calls, title, known.lang);
      if (hit == null) continue;
      found.add(title.key);
      final chapters = await calls.run(() => source.chapters(hit.url));
      if (chapters == null) continue;
      ratios.add(math.min(1, _count(chapters) / title.chapters));
      if (chapters.isNotEmpty) read.add((hit.url, chapters));
    }
    final widths = <int>[];
    var loaded = 0;
    final picked = _spread(read, sampledChapters);
    for (final (url, chapters) in picked) {
      final middle = chapters[chapters.length ~/ 2].url;
      final got = await _pages(source, calls, url, middle);
      widths.addAll(got.whereType<int>());
      if (got.isNotEmpty && !got.contains(null)) loaded++;
    }
    return SourceSample(
      record: measuredRecord(
        known,
        at: now().toUtc(),
        calls: calls,
        asked: asked,
        found: found.length,
        complete: complete(),
        ratios: ratios,
        widths: widths,
        chaptersTried: picked.length,
        chaptersLoaded: loaded,
      ),
      found: found,
      answered: calls.okShare,
    );
  }

  Future<MangaSummary?> _find(
    MangaSource source,
    EvalCalls calls,
    EvalTitle title,
    String lang,
  ) async {
    for (final query in title.queries(lang)) {
      final page = await calls.run(
        () => source.search(query, 1),
        emptyIs404: true,
      );
      final hit = bestHit(page?.items ?? const [], title.names(lang));
      if (hit != null) return hit;
      if (calls.isDead) return null;
    }
    return null;
  }

  /// The widths of some pages of a chapter, null for one that did not load.
  Future<List<int?>> _pages(
    MangaSource source,
    EvalCalls calls,
    String mangaUrl,
    String chapterUrl,
  ) async {
    final pages = await calls.run(
      () => source.pages(pageAddress(source, mangaUrl, chapterUrl)),
    );
    if (pages == null) return const [];
    Future<int?> load(PageRef p) =>
        calls.run(() => imageWidth(p), count: false);
    return [
      for (final p in _spread(pages, sampledPages))
        await load(p) ?? await load(p),
    ];
  }
}

/// How many chapters [list] has: several groups may offer the same one.
int _count(List<ChapterInfo> list) {
  final numbers = {for (final c in list) ?c.number};
  return numbers.isEmpty ? list.length : numbers.length;
}

/// [n] of [all], evenly spread.
List<T> _spread<T>(List<T> all, int n) => all.length <= n
    ? all
    : [for (var i = 0; i < n; i++) all[(2 * i + 1) * all.length ~/ (2 * n)]];
