import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_wiring.dart';
import 'package:kartka/source_health/eval/source_evaluator.dart';
import 'package:kartka/source_health/scoring/profile.dart';
import 'package:kartka/source_health/source_health_feature.dart';
import 'package:kartka/sync/rtdb_reader.dart';
import 'package:kartka/sync/rtdb_transport.dart';
import 'package:kartka/sync/rtdb_writer.dart';

import '../../browse/fakes.dart';

// A 3x1 image.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAIAAACUgoPjAAAAC0lEQVR4nGNggAEAAAoAAX'
  '+AdF4AAAAASUVORK5CYII=',
);

FakeKartkaHttp _http(Object? Function(String url) answer) =>
    FakeKartkaHttp((r) {
      final a = answer('${r.url}');
      if (a is int) return FakeKartkaHttp.text('', status: a);
      if (a is Uint8List) return KartkaResponse(statusCode: 200, bodyBytes: a);
      throw Exception('no route to host');
    });

class _Job implements BackgroundJob {
  Future<void> Function()? work;
  Future<void> Function()? stop;

  @override
  Future<void> serve({
    required Future<void> Function() work,
    required Future<void> Function() stop,
  }) async {
    this.work = work;
    this.stop = stop;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  KartkaRegistry registry({
    FakeKartkaHttp? http,
    bool extensions = true,
    List<Object> services = const [],
  }) => KartkaRegistry.build(
    memoryPlatform(
      http: http,
      extensions: extensions ? FakeExtensionRuntime() : null,
    ),
    [
      sourceHealthFeature,
      (_) => KartkaFeature(id: 'others', services: services),
    ],
  );

  test('there is no check where extensions do not run', () {
    final web = registry(extensions: false);
    expect(web.maybe<SourceEvaluator>(), isNull);
    expect(web.maybe<EvalGate>(), isNull);
  });

  test('the check reads the parts of the app', () async {
    final db = InMemoryRtdb();
    final reader = InMemoryRtdbReader();
    final parts = registry(
      http: _http((_) => _png),
      services: [
        reader,
        TransportRtdbWriter(() async => db),
        StaticSourceProvider([FakeSource('suwayomi:1')]),
      ],
    );
    final evaluator = parts.maybe<SourceEvaluator>()!;
    expect(parts.maybe<EvalGate>(), same(evaluator.gate));
    expect(evaluator.reader(), same(reader));
    expect(evaluator.writer(), isNotNull);
    // The first look builds the source list, which fills a moment later.
    evaluator.installed('suwayomi:1');
    await pumpEventQueue();
    expect(evaluator.installed('suwayomi:1'), isNotNull);
    expect(evaluator.installed('suwayomi:2'), isNull);
    // Without the extension part there is no store.
    expect(await evaluator.store(), isEmpty);
    expect(
      (await evaluator.profile()).keepScore,
      defaultScoringProfile.keepScore,
    );
    await evaluator.gate.ready();
    final measurer = await evaluator.measurer();
    expect(measurer.titles, hasLength(40));
    const page = PageRef(index: 0, imageUrl: 'https://img/1.png');
    expect(await measurer.imageWidth(page), 3);
  });

  test('the check runs in the time Android gives the app', () async {
    final job = _Job();
    final parts = KartkaRegistry.build(
      memoryPlatform(extensions: FakeExtensionRuntime(), job: job),
      [sourceHealthFeature],
    );
    expect(parts.maybe<SourceEvaluator>(), isNotNull);
    // Without sync there is nothing to check against.
    await job.work!();
    await job.stop!();
  });

  test('a network is one that answers', () async {
    Future<bool> net(Object? answer) => hasNetwork(_http((_) => answer));
    expect(await net(204), isTrue);
    // A login page of a hotel, say.
    expect(await net(200), isFalse);
    expect(await net(null), isFalse);
    final gate = registry(http: _http((_) => 204)).maybe<EvalGate>()!;
    expect(await gate.lostNetwork(), isFalse);
  });
}
