import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';
import 'package:kartka/source_health/eval/eval_state.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

void main() {
  late MemoryKeyValueStore kv;
  late EvalState state;
  final today = DateTime.utc(2026, 12, 29);
  setUp(() {
    kv = MemoryKeyValueStore();
    state = EvalState(kv, now: () => today);
  });

  SourceSample sample(String id, DateTime? at) => SourceSample(
    record: SourceHealthRecord(
      id: id,
      name: id,
      origin: 'suwayomi',
      probedAt: at,
    ),
    found: const {'anilist:1'},
  );

  test('keeps fresh samples and drops outdated or broken ones', () async {
    await state.add(sample('a', today.subtract(const Duration(days: 6))));
    await state.add(sample('b', today.subtract(const Duration(days: 8))));
    await state.add(sample('c', null));
    await kv.set('${EvalState.samplePrefix}d', '{');
    final kept = await state.samples();
    expect(kept.keys, ['a']);
    expect(kept['a']!.found, {'anilist:1'});
    expect((await kv.entries(prefix: EvalState.samplePrefix)).keys, [
      '${EvalState.samplePrefix}a',
    ]);
  });

  test('a package the app died in twice is left alone', () async {
    for (var i = 0; i < EvalState.maxTries; i++) {
      // A new process each time: the last one never came to `end`.
      expect(await EvalState(kv).begin('pkg.a'), isTrue);
    }
    expect(await state.suspects(), {'pkg.a'});
    expect(await state.begin('pkg.a'), isFalse);
    expect(await state.begin('pkg.b'), isTrue);
    await state.end('pkg.b');
    await state.clear();
    expect(await state.begin('pkg.a'), isTrue);
  });

  test('an app closed by the user blames no package', () async {
    for (var i = 0; i < 5; i++) {
      final run = EvalState(kv);
      expect(await run.begin('pkg.a'), isTrue);
      await run.pause();
    }
    expect(await EvalState(kv).begin('pkg.a'), isTrue);
    final again = EvalState(kv);
    expect(await again.begin('pkg.a'), isTrue);
    await again.pause();
    expect(await kv.get('${EvalState.tryPrefix}pkg.a'), '1');
  });

  test('clear leaves nothing of the run', () async {
    await state.add(sample('a', today));
    await state.begin('pkg.a');
    await kv.set('other', '1');
    await state.clear();
    expect((await kv.entries()).keys, ['other']);
  });
}
