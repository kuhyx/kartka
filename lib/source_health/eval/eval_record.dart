import 'package:kartka/source_health/eval/eval_calls.dart';
import 'package:kartka/source_health/model/metrics.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/scoring/profile.dart';
import 'package:kartka/source_health/thresholds.dart';

const _webview = 'webview';

/// The record of the source [known] names, from what its check counted; not
/// judged yet (contract §5).
SourceHealthRecord measuredRecord(
  SourceHealthRecord known, {
  required DateTime at,
  required EvalCalls calls,
  required int asked,
  required int found,
  required int complete,
  required List<double> ratios,
  required List<int> widths,
  required int chaptersTried,
  required int chaptersLoaded,
}) {
  final sent = calls.sent;
  double? share(int part, int of) => of == 0 ? null : round3(part / of);
  final challenges = calls.failures.nonNulls.toList();
  final hard = challenges.where((k) => k != _webview).length;
  final times = [...calls.times]..sort();
  int? percentile(int p) =>
      times.isEmpty ? null : times[(p * times.length / 100).ceil() - 1];
  return SourceHealthRecord(
    id: known.id,
    name: known.name,
    lang: known.lang,
    origin: known.origin,
    pkg: known.pkg,
    availability: known.availability,
    langScope: known.lang == 'all' ? 'unrestricted' : 'en+ja',
    probedAt: at,
    uptime: UptimeMetric(
      probes: sent,
      ok: calls.times.length,
      ratio: share(calls.times.length, sent),
      status: sent >= HealthThresholds.uptimeProbesTarget
          ? UptimeStatus.finalized
          : UptimeStatus.accruing,
    ),
    latency: LatencyMetric(p50: percentile(50), p95: percentile(95)),
    blocking: BlockingMetric(
      challengeRate: share(challenges.length, sent) ?? 0,
      kinds: {...challenges}.toList()..sort(),
      hardRate: share(hard, sent) ?? 0,
    ),
    coverage: CoverageMetric(
      referenceSize: asked,
      found: found,
      ratio: share(found, asked),
      complete: complete,
      completeRatio: share(complete, asked),
    ),
    completeness: CompletenessMetric(
      sampled: ratios.length,
      medianRatio: ratios.isEmpty ? null : round3(_median(ratios)),
    ),
    imageQuality: ImageQualityMetric(
      sampledPages: widths.length,
      medianWidthPx: widths.isEmpty ? null : _median(widths).round(),
    ),
    pagesLoad: PagesLoadMetric(
      ratio: share(chaptersLoaded, chaptersTried),
      sampled: chaptersTried,
    ),
    flags: [if (challenges.contains(_webview)) needsBrowserEngineFlag],
    // Only for want of a browser engine is a flag, not a dead source.
    unreachable: calls.isDead && calls.failures.any((k) => k != _webview),
  );
}

double _median(List<num> values) {
  final v = [...values]..sort();
  final mid = v.length ~/ 2;
  return v.length.isOdd ? v[mid].toDouble() : (v[mid - 1] + v[mid]) / 2;
}
