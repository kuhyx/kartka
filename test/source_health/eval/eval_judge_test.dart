import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/source_health/eval/eval_judge.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/model/metrics.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/scoring/profile.dart';

import 'eval_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SourceSample> sample(
    EvalSource source, {
    String origin = 'suwayomi',
    int width = 1067,
  }) =>
      quickMeasurer(width: width)
          .measure(source, named(source.ref.id, origin: origin));

  EvalVerdict judge(
    List<SourceSample> samples, {
    List<SourceHealthRecord> others = const [],
    Set<String> deadBefore = const {},
  }) => judgeSamples(
    samples,
    others: others,
    profile: defaultScoringProfile,
    deadBefore: deadBefore,
  );

  test('a full source is kept; the same titles again are a subset', () async {
    final v = judge([
      await sample(EvalSource(id: 'full')),
      await sample(EvalSource(id: 'less', has: 11), width: 1000),
      await sample(EvalSource(id: 'wide', has: 11), width: 1100),
    ]);
    final by = {for (final r in v.records) r.id: r};
    expect(v.rejected, isEmpty);
    expect(v.records.map((r) => r.rank), [1, 2, 3]);
    expect(by['full']!.verdict, HealthVerdict.keep);
    expect(by['full']!.cutReasons, isEmpty);
    expect(by['less']!.subsetOf!.sourceId, 'full');
    expect(by['less']!.subsetOf!.overlap, 1);
    expect(by['less']!.cutReasons, contains('subset'));
    // Wider pages than any better source: not a subset.
    expect(by['wide']!.subsetOf, isNull);
  });

  test('a poor source is gone for good, a built-in one stays', () async {
    final v = judge([
      await sample(EvalSource(id: 'poor', has: 1)),
      await sample(EvalSource(id: 'own', has: 1), origin: 'native'),
    ]);
    expect(v.rejected, {'poor'});
    expect(v.records.single.id, 'own');
    expect(v.records.single.verdict, HealthVerdict.cut);
    expect(v.records.single.cutReasons, ['coverage<0.60']);
  });

  test('a poor source that failed often gets another chance', () async {
    final s = await sample(
      EvalSource(id: 'poor', has: 4, pagesError: Exception('odd')),
    );
    expect(s.answered, lessThan(1));
    final shaky = SourceSample(record: s.record, found: s.found, answered: .5);
    expect(judge([shaky]).rejected, isEmpty);
    expect(judge([s]).rejected, {'poor'});
  });

  test('a dead source goes only when it was dead last time too', () async {
    final dead = await sample(EvalSource(id: 'dead', error: Exception('odd')));
    final first = judge([dead]);
    expect(first.rejected, isEmpty);
    expect(first.records.single.cutReasons, contains('unreachable'));
    expect(first.records.single.verdict, HealthVerdict.cut);
    expect(judge([dead], deadBefore: {'dead'}).rejected, {'dead'});
  });

  test('an extension that did not load never goes for good', () {
    final v = judge([SourceSample(record: named('a'))], deadBefore: {'a'});
    expect(v.rejected, isEmpty);
    expect(v.records.single.id, 'a');
  });

  test('records passed on keep their numbers but are ranked', () async {
    const plugin = SourceHealthRecord(
      id: 'plugin:x',
      name: 'x',
      origin: 'plugin',
    );
    final v = judge([await sample(EvalSource(id: 'full'))], others: [plugin]);
    expect(v.rejected, isEmpty);
    expect(v.records.map((r) => r.id), ['full', 'plugin:x']);
    expect(v.records.last.rank, 2);
  });

  test('cut reasons follow the numbers', () {
    SourceHealthRecord r({
      double? uptime,
      UptimeStatus status = UptimeStatus.finalized,
      BlockingMetric? blocking,
      double? found,
    }) => SourceHealthRecord(
      id: 'a',
      name: 'a',
      origin: 'suwayomi',
      uptime: UptimeMetric(ratio: uptime, status: status),
      blocking: blocking,
      coverage: CoverageMetric(ratio: found),
    );
    expect(cutReasonsOf(named('a')), isEmpty);
    expect(cutReasonsOf(r(uptime: .9)), ['uptime<0.95']);
    expect(cutReasonsOf(r(uptime: .9, status: UptimeStatus.accruing)), isEmpty);
    expect(
      cutReasonsOf(
        r(
          blocking: const BlockingMetric(
            challengeRate: .6,
            hardRate: .5,
            kinds: ['403'],
          ),
        ),
      ),
      ['blocking>=0.50'],
    );
    expect(
      cutReasonsOf(
        r(blocking: const BlockingMetric(hardRate: .1, kinds: ['429'])),
      ),
      ['blocking'],
    );
    expect(
      cutReasonsOf(r(blocking: const BlockingMetric(kinds: ['webview']))),
      isEmpty,
    );
    expect(cutReasonsOf(r(found: .59)), ['coverage<0.60']);
  });
}
