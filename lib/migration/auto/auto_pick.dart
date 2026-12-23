/// Pure rules of the automatic migration: which entries go first, which
/// alternative an entry moves to, and why none qualified.
library;

import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/migration/auto/auto_misses.dart';
import 'package:kartka/migration/better/better_match.dart';
import 'package:kartka/migration/candidates/migration_candidate.dart';
import 'package:kartka/migration/same_manga.dart';

/// [MoveReason.notInstalled] entries (no source at all) before the rest;
/// the library order otherwise (a stable sort).
List<T> noSourceFirst<T>(List<T> items, MoveReason Function(T) reasonOf) {
  int group(T i) => reasonOf(i) == MoveReason.notInstalled ? 0 : 1;
  final indexed = items.indexed.toList()
    ..sort((a, b) {
      final byGroup = group(a.$2).compareTo(group(b.$2));
      return byGroup != 0 ? byGroup : a.$1.compareTo(b.$1);
    });
  return [for (final (_, i) in indexed) i];
}

/// What [pickTarget] decided for one entry.
sealed class AutoPick {
  const new();
}

/// The entry moves to [to].
final class AutoMove extends AutoPick {
  /// Moves to [to].
  const new(this.to);

  /// The chosen alternative.
  final MigrationCandidate to;
}

/// No alternative qualified; [cause] says why in a few stable words (it is
/// part of the report's signature), [detail] adds the varying facts.
final class AutoMiss extends AutoPick {
  /// Misses for [cause].
  const new(this.cause, this.detail);

  /// Why, e.g. `only weak matches`.
  final String cause;

  /// The lanes, the best score and what was known of the entry.
  final String detail;
}

/// The score an alternative of [wanted] needs to move: [strongMatch], or
/// [titleOnlyMatch] when it is known by title and count only (its
/// source is gone and this device never stored its details), as then an
/// exact title with a plausible count is all that can agree. A hair
/// under, as the weighted sum of a score at the bar (0.45 + 0.25 + 0.1)
/// can land a rounding step below it.
double autoBar(MangaFacts wanted) =>
    (wanted.authors.isEmpty && wanted.description == null
        ? titleOnlyMatch
        : strongMatch) -
    _hair;

/// The bar when no alternative reaches [autoBar]: an exact title with a
/// plausible count and nothing against it, as when the alternative lists
/// no authors and the entry has no synopsis, so nothing else can agree.
const double fallbackBar = titleOnlyMatch - _hair;

const double _hair = 1e-9;

/// The alternatives of [found] sure enough to move to, best first: the ones
/// at [autoBar] that list chapters, then the ones at [fallbackBar]; each by
/// the most chapters, then the newest chapter upload, then the matcher's
/// order.
List<MigrationCandidate> sureTargets(EntryCandidates found) {
  final epoch = DateTime.utc(0);
  final out = <MigrationCandidate>{};
  for (final bar in {autoBar(found.wanted), fallbackBar}) {
    final passing = [
      for (final c in found.best)
        if (c.score >= bar && (c.chapters ?? 0) > 0) c,
    ];
    final ordered = passing.indexed.toList()
      ..sort((a, b) {
        final byCount = b.$2.chapters!.compareTo(a.$2.chapters!);
        if (byCount != 0) return byCount;
        final byNewest = (b.$2.newest ?? epoch).compareTo(a.$2.newest ?? epoch);
        return byNewest != 0 ? byNewest : a.$1.compareTo(b.$1);
      });
    out.addAll([for (final (_, c) in ordered) c]);
  }
  return out.toList();
}

/// The alternative of [found] to move to, the first of [sureTargets]; an
/// [AutoMiss] when there is none.
AutoPick pickTarget(EntryCandidates found) {
  if (sureTargets(found).firstOrNull case final to?) return AutoMove(to);
  return AutoMiss(_causeOf(found, fallbackBar), describe(found));
}

/// Every cause an [AutoMiss] (or a failed lookup, `error`) can have, with
/// its short label, in the fixed order of the run's summary report.
const autoMissCauses = [
  ('no title match on any source', 'no title'),
  ('only weak matches', 'weak'),
  ('strong matches list no chapters', 'no chapters'),
  ('every search failed', 'searches failed'),
  ('no healthy source to search', 'no target sources'),
  ('error', 'errors'),
];

/// The causes of [autoMissCauses] that are a fault (a lookup threw, every
/// search failed, nothing to search) and so file the run's report; the
/// others (no title, weak, no chapters) are an outcome: the entry has no
/// better home, kept in the device log, and the weak ones in the review walk.
const autoMissFaults = {
  'every search failed',
  'no healthy source to search',
  'error',
};

/// The run's summary of [missed] (count by cause) out of [of] entries:
/// every cause always listed, so masked it reads the same each run.
String autoMissSummary(Map<String, int> missed, int of) {
  final total = missed.values.fold(0, (a, b) => a + b);
  final counts = [
    for (final (cause, label) in autoMissCauses) '$label ${missed[cause] ?? 0}',
  ];
  return 'AutoMigrate could not move $total of $of entries '
      '(${counts.join(', ')})';
}

final _rateLimited = RegExp(
  r'Too many requests|HTTP error 429|KartkaHttpException\(429,',
  caseSensitive: false,
);

/// Whether a search's [error] is an outage, not a fault: the environment
/// ([isEnvironmentError]), a dropped or timed-out request (the finder's own
/// timeout included: a phone that dozes holds a DNS lookup past it), or a
/// rate limit. A later run gets through; a ticket could fix none of them.
bool isSearchOutage(Object error) =>
    isEnvironmentError(error) ||
    isTransientNetworkError(error) ||
    _rateLimited.hasMatch('$error');

String _causeOf(EntryCandidates found, double bar) {
  if (found.lanes.isEmpty) return 'no healthy source to search';
  if (found.best.isEmpty) {
    if (!found.lanes.every((l) => l.state == LaneState.failed)) {
      return 'no title match on any source';
    }
    // Every search failed on the environment (the phone offline, the server
    // down): no fault of ours, and the run is not a try to count (2209b3d8).
    final err = found.searchError;
    return err != null && isSearchOutage(err)
        ? offlineCause
        : 'every search failed';
  }
  if (found.best.any((c) => c.score >= bar)) {
    return 'strong matches list no chapters';
  }
  return 'only weak matches';
}

/// The lanes, the best alternatives, what was known of the entry and the
/// first search error, for the device log.
String describe(EntryCandidates found) {
  final w = found.wanted;
  final lanes = [
    for (final l in found.lanes) '${l.source.ref.name}=${l.state.name}',
  ].join(' ');
  final best = [for (final c in found.best.take(3)) _hit(c)].join('; ');
  final known = [
    if (w.altTitles.isNotEmpty) 'names=${w.altTitles.length}',
    if (w.authors.isNotEmpty) 'authors',
    if (w.description != null) 'description',
    if (w.chapters != null) 'chapters=${w.chapters}',
    if (w.readChapter != null) 'read=${w.readChapter}',
  ];
  final err = found.searchError;
  return 'lanes: $lanes | best: ${best.isEmpty ? 'none' : best} | known: '
      '${known.isEmpty ? 'title only' : known.join(',')}'
      '${err == null ? '' : ' | error: ${_short('$err')}'}';
}

String _short(String text) =>
    text.length <= 160 ? text : '${text.substring(0, 157)}...';

String _hit(MigrationCandidate c) =>
    '${c.source.ref.name} "${c.manga.title}" '
    '${c.score.toStringAsFixed(3)} ch=${c.chapters ?? '?'}';
