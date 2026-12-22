/// Library-local ports (contracts §9 tail, §10).
///
/// The Library screen needs facts other parts own. Each port lives here, in
/// the consumer's directory; its owner registers a real implementation in
/// `KartkaFeature.services` and the screen picks it up with
/// `registry.maybe<T>()`, falling back to the no-op default below.
///
/// The `const new();` lines are `coverage:ignore-line`: every use is a
/// compile-time constant, so whether the VM ever runs the constructor (and
/// reports it) varies from run to run, which failed the 100 % gate with
/// the tests green.
library;

import 'package:flutter/foundation.dart';
import 'package:kartka/core/models/manga_key.dart';

/// Unread chapter count per entry. Supplied by browse (chapter cache).
abstract interface class UnreadCounts {
  /// Emits the unread count for [key], or `null` when unknown.
  Stream<int?> watch(MangaKey key);
}

/// Whether an entry has offline chapters. Supplied by downloads.
abstract interface class DownloadedLookup {
  /// Emits `true` while at least one chapter of [key] is stored offline.
  Stream<bool> hasDownloads(MangaKey key);
}

/// Whether an entry is bound to a tracker. Supplied by tracking.
abstract interface class TrackedLookup {
  /// Emits `true` while [key] is bound to AniList or MAL.
  Stream<bool> isTracked(MangaKey key);
}

/// What auto-shelving reads of one entry: the newest chapter upload
/// (`null` when no chapter is dated) and whether every chapter is read.
typedef ShelfFacts = ({DateTime? newestUpload, bool allRead});

/// [ShelfFacts] from the chapters this device stored. Supplied by browse.
abstract interface class ShelfFactsLookup {
  /// Facts of [key]; `null` when this device never stored its chapters.
  /// Never fetches.
  Future<ShelfFacts?> of(MangaKey key);
}

/// Default [ShelfFactsLookup]: nothing known, so nothing is shelved.
class NoShelfFacts implements ShelfFactsLookup {
  /// Creates the no-op port.
  const new(); // coverage:ignore-line

  @override
  Future<ShelfFacts?> of(MangaKey key) async => null;
}

/// A background pass over the library another part runs (duplicate
/// merging). The Library starts every registered one on its first load,
/// beside auto-shelving; never awaited by a screen.
abstract interface class LibraryStartTask {
  /// Runs the pass unless its own gate says it ran recently.
  Future<void> start();
}

/// Default [UnreadCounts]: no badge.
class NoUnreadCounts implements UnreadCounts {
  /// Creates the no-op port.
  const new(); // coverage:ignore-line

  @override
  Stream<int?> watch(MangaKey key) => Stream.value(null);
}

/// Default [DownloadedLookup]: nothing downloaded.
class NoDownloadedLookup implements DownloadedLookup {
  /// Creates the no-op port.
  const new(); // coverage:ignore-line

  @override
  Stream<bool> hasDownloads(MangaKey key) => Stream.value(false);
}

/// Default [TrackedLookup]: nothing tracked.
class NoTrackedLookup implements TrackedLookup {
  /// Creates the no-op port.
  const new(); // coverage:ignore-line

  @override
  Stream<bool> isTracked(MangaKey key) => Stream.value(false);
}

/// "Update all": checks every library manga for new chapters. Supplied by
/// updates; one shared run, so the Library and Updates tabs show the same
/// progress. Notifies listeners whenever [progress] changes.
abstract interface class LibraryUpdater implements Listenable {
  /// The run in flight, or `null` when idle.
  UpdateProgress? get progress;

  /// Checks every library manga; a call while a run is in flight joins it.
  Future<UpdateSummary> updateAll();
}

/// How far an update-all run is.
@immutable
class UpdateProgress {
  /// [done] of [total] manga checked.
  const new(this.done, this.total);

  /// Manga checked so far.
  final int done;

  /// Manga in the run.
  final int total;

  /// The progress line, e.g. `Checking 12/87`.
  String get label => 'Checking $done/$total';

  @override
  bool operator ==(Object other) =>
      other is UpdateProgress && other.done == done && other.total == total;

  @override
  int get hashCode => Object.hash(done, total);
}

/// What an update-all run found.
@immutable
class UpdateSummary {
  /// [newChapters] across [manga]; [failed] manga could not be checked,
  /// [notChecked] were skipped because their server was unreachable or
  /// blocks this network ([blockedBy]), and [unavailable] because their
  /// source is not installed.
  const new({
    this.newChapters = 0,
    this.manga = 0,
    this.failed = 0,
    this.notChecked = 0,
    this.unavailable = 0,
    this.blockedBy = const [],
  });

  /// New chapters found.
  final int newChapters;

  /// Manga with at least one new chapter.
  final int manga;

  /// Manga whose check failed (a source error, not the network).
  final int failed;

  /// Manga not checked because the network or their server was down.
  final int notChecked;

  /// Manga skipped because no installed source owns them.
  final int unavailable;

  /// Sites that block this network's address: no run can check their manga
  /// from here, another network may.
  final List<String> blockedBy;

  /// The snackbar line.
  String get message => [
    if (newChapters == 0)
      'No new chapters'
    else
      '$newChapters new chapter${newChapters == 1 ? '' : 's'} in $manga manga',
    if (failed > 0) '$failed failed',
    if (notChecked > 0) 'offline: $notChecked not checked',
    for (final site in blockedBy) '$site blocks this network',
    if (unavailable > 0) '$unavailable from sources not installed',
  ].join(' · ');
}
