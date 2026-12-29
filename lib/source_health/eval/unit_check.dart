import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/source_health/eval/eval_catalog.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/eval/eval_state.dart';
import 'package:kartka/source_health/eval/source_measure.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/sources/device_ext/device_trials.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';

/// Checks one [EvalUnit]: loads its extension for a moment, unless the app
/// has its sources, and measures each source.
class UnitCheck {
  /// Creates the checker.
  const new({
    required this.state,
    required this.gate,
    required this.trials,
    required this.installed,
    this.now = DateTime.now,
  });

  /// Counts the starts of an extension.
  final EvalState state;

  /// Holds the check while the app is busy.
  final EvalGate gate;

  /// Loads extensions that are not installed.
  final DeviceTrials trials;

  /// The app's own source with an id, if it has one.
  final MangaSource? Function(String id) installed;

  /// The clock.
  final DateTime Function() now;

  /// Checks the sources of [unit] one after another and hands out each when
  /// it is done; none when the app died in it before, or a built-in source
  /// is not there.
  Stream<SourceSample> check(EvalUnit unit, SourceMeasurer measure) async* {
    final own = [for (final s in unit.sources) ?installed(s.id)];
    final entry = unit.entry;
    if (own.length == unit.sources.length) {
      yield* _measure(unit, own, measure);
      return;
    }
    if (entry == null || !await state.begin(entry.pkg)) return;
    final done = <String>{};
    try {
      await gate.ready();
      await for (final s in _measure(unit, await _load(entry), measure)) {
        done.add(s.record.id);
        yield s;
      }
    } on Object {
      // The extension itself does not load: nothing to read it with.
      for (final s in unit.sources) {
        if (!done.contains(s.id)) yield _dead(s);
      }
    } finally {
      await trials.end(entry.pkg);
      await state.end(entry.pkg);
    }
  }

  Future<List<MangaSource>> _load(RepoExtension entry) async {
    try {
      return await trials.start(entry);
    } on Object {
      if (!await gate.lostNetwork()) rethrow;
      return await trials.start(entry);
    }
  }

  SourceSample _dead(SourceHealthRecord s) => SourceSample(
    record: SourceHealthRecord.fromJson({
      ...s.toJson(),
      'unreachable': true,
      'probedAt': now().toUtc().toIso8601String(),
    })!,
  );

  Stream<SourceSample> _measure(
    EvalUnit unit,
    List<MangaSource> sources,
    SourceMeasurer measure,
  ) async* {
    for (final s in unit.sources) {
      for (final source in sources) {
        if (source.ref.id == s.id) yield await measure.measure(source, s);
      }
    }
  }
}
