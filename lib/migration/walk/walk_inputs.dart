import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

/// What the migration walk reads besides the library: the scored
/// source-health records, the installed sources and the Keep
/// auto-install's flags; and, as the automatic run has them, what this
/// device stored of an entry and what a metadata service knows of it.
class MigrationInputs {
  /// Creates the inputs; without [flagOf] no source counts as failing.
  const new({
    required this.records,
    required this.sources,
    this.meta,
    this.flagOf,
    this.stored,
    this.known,
    this.ownTurn,
    this.cancelAhead,
  });

  /// The source-health records under the active profile.
  final Future<List<SourceHealthRecord>> Function() records;

  /// Every installed source (after the providers settled).
  final Future<List<MangaSource>> Function() sources;

  /// The published run's meta (its `rejectedIds`); none when absent.
  final Future<SourceHealthMeta?> Function()? meta;

  /// The auto-install flag of a source id, if any.
  final String? Function(String id)? flagOf;

  /// What this device stored of an entry (stands in for a dead source).
  final Future<DupeFacts?> Function(MangaKey key)? stored;

  /// What a metadata service knows of the series of a title (its other
  /// names, authors, description): a dead source's romaji title is an
  /// English one elsewhere.
  final Future<MangaFacts?> Function(String title)? known;

  /// Waits for a turn on an entry's own source (`CandidateFinder.ownTurn`).
  final Future<void> Function(String sourceId)? ownTurn;

  /// Cancels the look-ahead calls in flight, once the walk is left: a paged
  /// chapter list went on sending a request a second beside the next tap.
  final void Function()? cancelAhead;
}
