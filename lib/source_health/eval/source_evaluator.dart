import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kartka/core/diagnostics/diagnostic_entry.dart';
import 'package:kartka/core/diagnostics/diagnostics_log.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/source_health/eval/eval_catalog.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_judge.dart';
import 'package:kartka/source_health/eval/eval_publish.dart';
import 'package:kartka/source_health/eval/eval_state.dart';
import 'package:kartka/source_health/eval/source_measure.dart';
import 'package:kartka/source_health/eval/unit_check.dart';
import 'package:kartka/source_health/feed/rtdb_feed.dart';
import 'package:kartka/source_health/feed/source_health_feed.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/model/json_read.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/scoring/profile.dart';
import 'package:kartka/sources/device_ext/device_trials.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';
import 'package:kartka/sync/rtdb_reader.dart';
import 'package:kartka/sync/rtdb_writer.dart';

/// How far a running check is.
typedef EvalProgress = ({int done, int total});

/// Checks every source on the phone once a week and publishes the results
/// (contract §5). Runs only while the app is open and idle ([EvalGate]);
/// a closed app goes on from there at its next start ([EvalState]).
class SourceEvaluator {
  /// Creates the evaluator; it does nothing until [run].
  new({
    required this.state,
    required this.gate,
    required this.measurer,
    required this.trials,
    required this.store,
    required this.installed,
    required this.reader,
    required this.writer,
    required this.profile,
    this.diagnostics,
    this.now = DateTime.now,
    this.width = 6,
  });

  /// The results are renewed after this long.
  static const interval = Duration(days: 7);

  /// Checkpoint.
  final EvalState state;

  /// Holds the run while the app is busy.
  final EvalGate gate;

  /// Builds the checker of one source (loads the titles).
  final Future<SourceMeasurer> Function() measurer;

  /// Loads extensions that are not installed.
  final DeviceTrials trials;

  /// The extension store.
  final Future<List<RepoExtension>> Function() store;

  /// The app's own source with an id, if it has one.
  final MangaSource? Function(String id) installed;

  /// The published results; null without sync.
  final RtdbReader? Function() reader;

  /// Publishes; null without sync.
  final RtdbWriter? Function() writer;

  /// The active scoring profile.
  final Future<ScoringProfile> Function() profile;

  /// Where a run leaves its line.
  final DiagnosticsLog? diagnostics;

  /// The clock.
  final DateTime Function() now;

  /// How many extensions are checked at once.
  final int width;

  /// The running check; null when none runs.
  final progress = ValueNotifier<EvalProgress?>(null);

  late final _units = UnitCheck(
    state: state,
    gate: gate,
    trials: trials,
    installed: installed,
    now: now,
  );

  var _busy = false;

  /// Checks and publishes if the results are older than [interval], or at
  /// once with [force]. Whether it published.
  Future<bool> run({bool force = false}) async {
    final read = reader();
    final write = writer();
    if (_busy || read == null || write == null) return false;
    _busy = true;
    if (force) progress.value = (done: 0, total: 0);
    try {
      return await gate.watch(
        () => _run(read, write, force: force),
        onHide: () => unawaited(state.pause()),
      );
    } on Object catch (e) {
      await _log('$autoUpdateFailed: ${redactUrlQueries('$e')}');
      return false;
    } finally {
      _busy = false;
      progress.value = null;
    }
  }

  Future<bool> _run(
    RtdbReader read,
    RtdbWriter write, {
    required bool force,
  }) async {
    final meta = SourceHealthMeta.fromJson(
      await read.get(RtdbSourceHealthFeed.metaPath),
    );
    final last = meta?.generatedAt;
    // Without the old results every source ever rejected would come back.
    if (meta == null || last == null) return false;
    if (!force && now().difference(last) < interval) return false;
    final tree = asMap(await read.get(RtdbSourceHealthFeed.path)) ?? const {};
    final known = parseHealthCollection(tree);
    final index = await store();
    if (index.isEmpty) return false;
    final units = evalUnits(
      known: known,
      store: index,
      rejected: meta.rejectedIds,
    );
    final wanted = {for (final u in units) ...u.sources.map((s) => s.id)};
    final total = wanted.length;
    final samples = await state.samples()
      ..removeWhere((id, _) => !wanted.contains(id));
    final measure = await measurer();
    final watch = Stopwatch()..start();
    final unmeasured = <String>{};
    void show() => progress.value = (
      done: samples.length + unmeasured.length,
      total: total,
    );
    show();
    await runPooled(units, width, (unit) async {
      final due = [
        for (final s in unit.sources)
          if (!samples.containsKey(s.id)) s,
      ];
      if (due.isEmpty) return;
      final got = await _units.check(EvalUnit(due, entry: unit.entry), measure);
      for (final s in got) {
        samples[s.record.id] = s;
        await state.add(s);
      }
      unmeasured.addAll({
        for (final s in due)
          if (!samples.containsKey(s.id)) s.id,
      });
      show();
    });
    final active = await profile();
    final verdict = judgeSamples(
      [...samples.values],
      others: [
        for (final r in known)
          if (r.origin == 'plugin' || unmeasured.contains(r.id)) r,
      ],
      profile: active,
      deadBefore: {
        for (final r in known)
          if (r.unreachable) r.id,
      },
    );
    await write.patch(
      publishUpdate(
        verdict,
        oldKeys: tree.keys,
        old: meta,
        profile: active,
        candidates: total + meta.rejectedIds.length,
        at: now().toUtc(),
      ),
    );
    await state.clear();
    await _log(
      'checked $total in ${watch.elapsed.inMinutes} min, '
      'kept ${verdict.records.length}, dropped ${verdict.rejected.length}, '
      'left out ${unmeasured.length}',
    );
    return true;
  }

  Future<void> _log(String text) async => await diagnostics?.append(
    DiagnosticEntry(at: now().toUtc(), kind: sourceEvalKind, error: text),
  );
}
