import 'dart:async';

import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/json_fields.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/library/data/lww.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/migration/address_name.dart';
import 'package:kartka/migration/auto/auto_lookup.dart';
import 'package:kartka/migration/auto/auto_misses.dart';
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/auto/auto_plan.dart';
import 'package:kartka/migration/auto/auto_search.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/first_value.dart';
import 'package:kartka/migration/migration_backup.dart';
import 'package:kartka/migration/migration_deps.dart';
import 'package:kartka/migration/migrator.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';

export 'package:kartka/migration/auto/auto_misses.dart';
export 'package:kartka/migration/auto/auto_pick.dart';
export 'package:kartka/migration/auto/auto_plan.dart';

/// Kind of the device-only lines of a run: each move and the counts.
const autoMigrateKind = 'migration.auto';

/// Kind of a run's summary of what it could not move, and of a failed or
/// skipped run (uploaded: a board ticket). The entries it missed are
/// [autoMigrateKind] lines, each with its cause.
const autoMigrateFailKind = 'migration.autofail';

/// Device-local key of the last finished run's instant.
const autoMigrateLastRunKey = 'migration.auto.lastRun';

/// Device-local key of the ids of the sources the finished runs had, one per
/// line.
const autoMigrateSourcesKey = 'migration.auto.sources';

/// A run is skipped when one finished less than this ago, unless a source was
/// installed since: an entry that found no home may have one there.
const autoMigrateEvery = Duration(hours: 6);

/// How often the gate is checked while the app stays open.
const autoMigrateCheck = Duration(hours: 1);

/// Fixed frame of every report, so its signature is its message, never
/// the screen that happened to be on top.
const autoMigrateFrame =
    '#0      AutoMigrator.run '
    '(package:kartka/migration/auto/auto_migrator.dart)';

/// The counts of one run; null fields when it was skipped.
typedef AutoRun = ({int moved, int missed, String? skipped});

/// Moves every library entry whose source should be left (`moveReason`:
/// not installed, cut, failing its test, unreachable, challenged) to the
/// best healthy source, in the background: entries with no source first,
/// to the strong match with the most chapters, then the newest upload
/// ([pickTarget]). An entry with no chapter left where it is may move to a
/// cut source too ([AutoSearch]). An entry it cannot move is logged with why; a run with
/// such entries files one report ([autoMigrateFailKind]) counting them by
/// cause, which always reads the same masked, so it stays one ticket, but
/// only when one of them is a fault ([autoMissFaults]): no match is an
/// outcome, left to the device log and the review walk.
/// The run's misses are kept on the device ([autoMigrateMissesKey]) for
/// the review walk. One backup precedes the first move.
class AutoMigrator implements LibraryStartTask {
  /// Every input is read lazily (the registry completes after the
  /// factories ran). [sources] answers null while a provider is unlisted.
  new({
    required this.deps,
    required this.inputs,
    required this.sources,
    required this.local,
    this.stored,
    this.lookup,
    this.updater,
    this.quiet,
    this.log,
    this.ticks,
    this.clock = utcNow,
    this.timeout = const Duration(seconds: 15),
  });

  /// Repositories and the backup store.
  final MigrationDeps Function() deps;

  /// Health records, run meta and auto-install flags (its `sources` unused).
  final MigrationInputs inputs;

  /// Every installed source once all providers listed; null before.
  final Future<List<MangaSource>?> Function() sources;

  /// Where [autoMigrateLastRunKey] lives.
  final KeyValueStore local;

  /// What this device stored of an entry (stands in for a dead source).
  final Future<DupeFacts?> Function(MangaKey key)? stored;

  /// The metadata service that gives an entry its other names and authors
  /// (MangaDex): a dead source's romaji title is an English one elsewhere.
  final TitleLookup? Function()? lookup;

  /// The shared "update all" run; a finished one checks the gate.
  final LibraryUpdater? Function()? updater;

  /// Holds the run's searches back while the user taps around.
  final UserQuiet? Function()? quiet;

  /// Where moves, counts and misses go.
  final DiagnosticsLog? log;

  /// Gate checks while the app stays open (default every
  /// [autoMigrateCheck]).
  final Stream<void>? ticks;

  /// Clock of the gate and the log lines.
  final DateTime Function() clock;

  /// Longest wait for one source request.
  final Duration timeout;

  Future<AutoRun>? _run;
  bool _started = false;

  /// Completes when no run is in flight.
  Future<void> get idle => _run ?? Future.value();

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final u = updater?.call();
    if (u != null) {
      var running = u.progress != null;
      u.addListener(() {
        final now = u.progress != null;
        if (running && !now) unawaited(_gated());
        running = now;
      });
    }
    (ticks ?? Stream<void>.periodic(autoMigrateCheck)).listen(
      (_) => unawaited(_gated()),
    );
    await _gated();
  }

  Future<void> _gated() async {
    final at = await local.get(autoMigrateLastRunKey);
    final last = DateTime.tryParse(at ?? '');
    if (last != null && clock().difference(last) < autoMigrateEvery) {
      final had = await _hadSources();
      final listed = had.isEmpty ? null : await sources();
      if (listed == null || listed.every((s) => had.contains(s.ref.id))) return;
    }
    await run();
  }

  Future<Set<String>> _hadSources() async {
    final ids = await local.get(autoMigrateSourcesKey);
    return {...?ids?.split('\n')};
  }

  /// One pass over the library; a call while one is in flight joins it.
  /// A run that throws is reported, never rethrown.
  Future<AutoRun> run() => _run ??= _runOnce()
      .catchError((Object err) async {
        await _report('AutoMigrate run failed: $err');
        return (moved: 0, missed: 0, skipped: 'failed');
      })
      .whenComplete(() => _run = null);

  Future<AutoRun> _runOnce() async {
    final (records, meta, listed) = await (
      inputs.records(),
      inputs.meta?.call() ?? Future.value(),
      sources(),
    ).wait;
    if (records.isEmpty) return await _skip('no health records');
    if (listed == null || listed.isEmpty) {
      return await _skip('sources not listed');
    }
    final d = deps();
    final entries = await firstValue(d.library.watch());
    final plan = planAutoMigration(
      entries: entries,
      records: records,
      installed: {for (final s in listed) s.ref.id: s},
      flagOf: inputs.flagOf ?? (_) => null,
      rejected: meta?.rejectedIds ?? const {},
    );
    final moving = plan.items;
    if (mostLookMissing(moving, entries.length) case final n?) {
      await _report(
        'AutoMigrate skipped the run: $n of ${entries.length} entries '
        'look not installed',
      );
      return await _skip('most sources missing');
    }
    final installed = {for (final s in listed) s.ref.id: s};
    final search = AutoSearch(plan, timeout: timeout, quiet: quiet?.call());
    var moved = 0;
    final missed = <String, int>{};
    final misses = <MangaKey, String>{};
    String? backup;
    Future<void> miss(
      MangaKey key,
      String what,
      String cause,
      String detail,
    ) async {
      missed[cause] = (missed[cause] ?? 0) + 1;
      misses[key] = cause;
      await _line(redactUrlQueries('$what: $cause | $detail'));
    }

    for (final m in moving) {
      final e = m.entry;
      final what =
          'missed "${_short(e.title)}" off ${e.sourceId} (${m.reason.name})';
      try {
        final progress = await firstValue(d.progress.watch(e.key));
        final facts = await stored?.call(e.key);
        final known = await lookupFacts(
          lookup?.call(),
          e.title,
          others: addressNames(e.mangaUrl).take(1).toList(),
        );
        final found = await runAsQuiet(
          () => search.find(
            e,
            own: installed[e.sourceId],
            readChapter: progress?.chapterNumber,
            stored: facts,
            known: known,
          ),
        );
        switch (pickTarget(found)) {
          case AutoMiss(:final cause, :final detail):
            final ownOnly =
                cause == noTitleCause && installed[e.sourceId] != null;
            await miss(e.key, what, ownOnly ? ownOnlyCause : cause, detail);
          case AutoMove(:final to):
            try {
              backup ??= await exportBackup(d);
            } on Object catch (err) {
              await _report('AutoMigrate backup failed, nothing moved: $err');
              return await _skip('backup failed');
            }
            await migrateEntry(d, from: e, target: to.source, to: to.manga);
            moved++;
            await _line(
              'moved "${e.title}" from ${e.sourceId} (${m.reason.name}) to '
              '${to.source.ref.id} "${to.manga.title}" ch=${to.chapters} '
              'score=${to.score.toStringAsFixed(3)}',
            );
        }
      } on Object catch (err) {
        await miss(
          e.key,
          what,
          isSearchOutage(err) ? offlineCause : 'error',
          '$err',
        );
      }
    }
    final ownOnly = missed.remove(ownOnlyCause) ?? 0;
    final missedCount = missed.values.fold(0, (a, b) => a + b);
    if (autoMissFaults.any((c) => (missed[c] ?? 0) > 0)) {
      await _report(autoMissSummary(missed, moving.length - ownOnly));
    }
    await saveAutoMisses(local, misses);
    // A run the network ended (every miss offline, nothing moved) did not
    // try: the next start tries again (2209b3d8).
    final offline = missed[offlineCause] ?? 0;
    if (moved > 0 || offline == 0 || offline < missedCount) {
      await local.set(autoMigrateLastRunKey, writeDate(clock()));
      // The earlier ones stay: a server that is away for one run is not new.
      final had = {...await _hadSources(), ...installed.keys};
      await local.set(autoMigrateSourcesKey, had.join('\n'));
    }
    if (moving.isNotEmpty) {
      await _line(
        'run: ${moving.length} to move, moved $moved, missed $missedCount, '
        'only on their own source $ownOnly',
      );
    }
    return (moved: moved, missed: missedCount, skipped: null);
  }

  Future<AutoRun> _skip(String why) async {
    await _line('run skipped: $why');
    return (moved: 0, missed: 0, skipped: why);
  }

  Future<void> _line(String text) async => await log?.append(
    DiagnosticEntry(at: clock(), kind: autoMigrateKind, error: text),
  );

  Future<void> _report(String text) async => await log?.append(
    DiagnosticEntry(
      at: clock(),
      kind: autoMigrateFailKind,
      error: redactUrlQueries(text),
      stack: const [autoMigrateFrame],
    ),
  );

  static String _short(String title) =>
      title.length <= 60 ? title : '${title.substring(0, 57)}...';
}
