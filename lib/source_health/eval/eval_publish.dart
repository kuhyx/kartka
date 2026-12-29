import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:kartka/source_health/eval/eval_judge.dart';
import 'package:kartka/source_health/feed/rtdb_feed.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/scoring/judge.dart';
import 'package:kartka/source_health/scoring/profile.dart';

/// The one update that publishes [verdict] (contract §5): every record, the
/// end of those in [oldKeys] without one, and the run's totals on top of
/// [old].
Map<String, Object?> publishUpdate(
  EvalVerdict verdict, {
  required Iterable<String> oldKeys,
  required SourceHealthMeta old,
  required ScoringProfile profile,
  required int candidates,
  required DateTime at,
}) {
  final rejected = {...old.rejectedIds, ...verdict.rejected};
  final stamp = at.toUtc().toIso8601String();
  final meta = SourceHealthMeta(
    // Told apart from the last publish by this id alone (keep_plan.dart).
    runId: 'phone-${stamp.substring(0, 16)}',
    generatedAt: at,
    candidates: candidates,
    tested: verdict.records.length,
    verdicts: countVerdicts(verdict.records),
    profile: profile,
    skipped: old.skipped,
    rejectedIds: rejected,
  );
  const root = RtdbSourceHealthFeed.path;
  return {
    for (final key in oldKeys) '$root/$key': null,
    for (final r in verdict.records)
      '$root/${sha1.convert(utf8.encode(r.id))}': r.toJson(),
    RtdbSourceHealthFeed.metaPath: {
      ...meta.toJson(),
      'rejected': rejected.length,
    },
  };
}
