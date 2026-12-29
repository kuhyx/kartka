import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/model/metrics.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

import 'eval_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SourceSample> measure(
    EvalSource source, {
    String origin = 'suwayomi',
    String lang = 'en',
    int width = 1067,
  }) => quickMeasurer(
    width: width,
    now: () => DateTime.utc(2026, 12, 29),
  ).measure(source, named(source.ref.id, origin: origin, lang: lang));

  test('a full source gets every metric', () async {
    final sample = await measure(EvalSource());
    final r = sample.record;
    expect(sample.found, hasLength(12));
    expect(sample.answered, 1);
    expect(r.probedAt, DateTime.utc(2026, 12, 29));
    expect(r.pkg, 'pkg.a');
    expect(r.langScope, 'en+ja');
    expect(r.coverage!.referenceSize, 12);
    expect((r.coverage!.found, r.coverage!.ratio), (12, 1));
    expect((r.coverage!.complete, r.coverage!.completeRatio), (12, 1));
    expect((r.completeness!.sampled, r.completeness!.medianRatio), (12, 1));
    // 12 searches + 12 chapter lists + 6 page lists; images do not count.
    expect((r.uptime!.probes, r.uptime!.ok), (30, 30));
    expect(r.uptime!.status, UptimeStatus.finalized);
    expect(r.latency!.p95, isNotNull);
    expect(r.blocking!.challengeRate, 0);
    expect((r.pagesLoad!.sampled, r.pagesLoad!.ratio), (6, 1));
    expect(r.imageQuality!.sampledPages, 12);
    expect(r.imageQuality!.medianWidthPx, 1067);
    expect(r.unreachable, isFalse);
    expect(r.flags, isEmpty);
  });

  test(
    'a poor source is done after ten titles, a built-in one is not',
    () async {
      final poor = EvalSource(has: 2);
      expect((await measure(poor)).record.coverage!.referenceSize, 10);
      final own = await measure(EvalSource(has: 2), origin: 'native');
      expect(own.record.coverage!.referenceSize, 12);
      expect(own.record.coverage!.found, 2);
    },
  );

  test('manga with too few chapters are found but not complete', () async {
    final r = (await measure(EvalSource(chapterCount: 7))).record;
    expect(r.coverage!.found, 10);
    expect(r.coverage!.complete, 0);
    expect(r.completeness!.medianRatio, .7);
  });

  test('without chapters nothing is opened', () async {
    final r = (await measure(EvalSource(chapterCount: 0))).record;
    expect((r.pagesLoad!.sampled, r.pagesLoad!.ratio), (0, null));
    expect(r.imageQuality!.medianWidthPx, isNull);
  });

  test('a source that answers nothing is dead after three requests', () async {
    final source = EvalSource(error: Exception('odd'));
    final sample = await measure(source, lang: 'all');
    expect(source.searches, hasLength(3));
    expect(sample.record.unreachable, isTrue);
    expect(sample.answered, 0);
    expect(sample.record.langScope, 'unrestricted');
    expect(sample.record.latency!.p50, isNull);
    expect(sample.record.completeness!.medianRatio, isNull);
  });

  test('one that wants a browser is flagged, not dead', () async {
    final sample = await measure(EvalSource(error: Exception('use WebView')));
    expect(sample.record.unreachable, isFalse);
    expect(sample.record.flags, [needsBrowserEngineFlag]);
    expect(sample.record.blocking!.kinds, ['webview']);
    expect(sample.record.blocking!.challengeRate, 1);
    expect(sample.record.blocking!.hardRate, 0);
  });

  test('chapters that do not open lower the pages share', () async {
    final sample = await measure(EvalSource(pagesError: Exception('403')));
    expect(sample.record.pagesLoad!.ratio, 0);
    expect(sample.record.blocking!.hardRate, .2);
    expect(sample.answered, .8);
  });

  test('a search that fails half way is not asked for more', () async {
    late final EvalSource source;
    source = _Dying(after: 4);
    final sample = await measure(source);
    expect(source.searches.length, lessThan(12));
    expect(sample.record.unreachable, isFalse);
  });

  test('a sample survives its JSON; other JSON is no sample', () async {
    final sample = await measure(EvalSource(has: 3));
    final back = SourceSample.fromJson(sample.toJson())!;
    expect(back.record.toJson(), sample.record.toJson());
    expect(back.found, sample.found);
    expect(back.answered, sample.answered);
    expect(SourceSample.fromJson(const {'found': <String>[]}), isNull);
    expect(SourceSample.fromJson('x'), isNull);
  });
}

/// Answers [after] searches, then none.
class _Dying extends EvalSource {
  new({required this.after});

  final int after;

  @override
  Future<Never> search(String query, int page) async {
    searches.add(query);
    throw StateError(searches.length > after ? 'odd' : 'HTTP 404');
  }
}
