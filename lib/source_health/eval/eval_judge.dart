import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/model/metrics.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/scoring/judge.dart';
import 'package:kartka/source_health/scoring/profile.dart';
import 'package:kartka/source_health/thresholds.dart';

/// A measured own score at or below this rejects a source for good (kuhy,
/// 2026-11-20).
const double rejectScore = 0.65;

/// Only a source that answered this share of its requests is judged on its
/// score for good: a bad hour is no reason.
const double rejectAnswered = 0.8;

/// The ranked records and the sources that are gone for good.
typedef EvalVerdict = ({
  List<SourceHealthRecord> records,
  Set<String> rejected,
});

/// Judges [samples] and ranks them with [others] (records passed on as they
/// are) under [profile]. [deadBefore]: the ids the last run could not reach.
EvalVerdict judgeSamples(
  List<SourceSample> samples, {
  required List<SourceHealthRecord> others,
  required ScoringProfile profile,
  required Set<String> deadBefore,
}) {
  final byId = {for (final s in samples) s.record.id: s};
  final base = rescore([
    for (final s in samples)
      _with(s.record, {'cutReasons': cutReasonsOf(s.record)}),
    ...others,
  ], profile);
  final gone = {
    for (final r in base)
      if (_isGone(r, byId[r.id]?.answered, deadBefore)) r.id,
  };
  final left = [
    for (final (i, r) in base.indexed)
      if (!gone.contains(r.id)) _subset(base, i, byId) ?? r,
  ];
  return (records: rescore(left, profile), rejected: gone);
}

bool _isGone(SourceHealthRecord r, double? answered, Set<String> deadBefore) =>
    answered != null &&
    r.origin != 'native' &&
    r.verdict == HealthVerdict.cut &&
    (r.unreachable
        ? deadBefore.contains(r.id)
        : answered >= rejectAnswered && r.score! <= rejectScore);

/// Why [r] scores low (contract §5), except `subset`.
List<String> cutReasonsOf(SourceHealthRecord r) {
  final uptime = r.uptime;
  final blocking = r.blocking;
  return [
    if (r.unreachable) 'unreachable',
    if (uptime?.status == UptimeStatus.finalized &&
        (uptime?.ratio ?? 1) < HealthThresholds.minUptimeRatio)
      'uptime<0.95',
    if ((blocking?.hardRate ?? 0) >= HealthThresholds.hardChallengeRate)
      'blocking>=0.50'
    else if ((blocking?.kinds ?? const []).any((k) => k != 'webview'))
      'blocking',
    if ((r.coverage?.ratio ?? 1) < HealthThresholds.minCoverageRatio)
      'coverage<0.60',
  ];
}

/// `ranked[at]` marked as a subset of the better source that has most of its
/// titles in at least its image width; null when none does.
SourceHealthRecord? _subset(
  List<SourceHealthRecord> ranked,
  int at,
  Map<String, SourceSample> samples,
) {
  final r = ranked[at];
  final mine = samples[r.id]?.found ?? const {};
  if (mine.isEmpty) return null;
  final width = r.imageQuality?.medianWidthPx ?? 0;
  var best = 0.0;
  String? by;
  for (final better in ranked.take(at)) {
    if (better.verdict == HealthVerdict.cut) continue;
    if ((better.imageQuality?.medianWidthPx ?? 0) < width) continue;
    final theirs = samples[better.id]?.found ?? const {};
    final overlap = mine.intersection(theirs).length / mine.length;
    if (overlap >= HealthThresholds.subsetOverlap && overlap > best) {
      best = overlap;
      by = better.id;
    }
  }
  if (by == null) return null;
  return _with(r, {
    'subsetOf': {'sourceId': by, 'overlap': round3(best)},
    'cutReasons': [...r.cutReasons, 'subset'],
  });
}

SourceHealthRecord _with(SourceHealthRecord r, Map<String, Object?> more) =>
    SourceHealthRecord.fromJson({...r.toJson(), ...more})!;
