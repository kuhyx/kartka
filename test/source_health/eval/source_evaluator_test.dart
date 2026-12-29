import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/core/diagnostics/diagnostics_log.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_state.dart';
import 'package:kartka/source_health/eval/source_evaluator.dart';
import 'package:kartka/source_health/feed/rtdb_feed.dart';
import 'package:kartka/source_health/feed/source_health_feed.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/scoring/profile.dart';
import 'package:kartka/sources/device_ext/device_trials.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';
import 'package:kartka/sync/rtdb_reader.dart';
import 'package:kartka/sync/rtdb_transport.dart';
import 'package:kartka/sync/rtdb_writer.dart';

import 'eval_fakes.dart';

const String _root = RtdbSourceHealthFeed.path;
const String _metaPath = RtdbSourceHealthFeed.metaPath;

class _Reader implements RtdbReader {
  new(this.db);

  final InMemoryRtdb db;

  @override
  Future<Object?> get(String path) => db.get(path);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One phone: its store, its database and what the sources answer.
class _Rig {
  new({DateTime? last, List<SourceHealthRecord> known = const []}) {
    db.tree.addAll({
      _root: {for (final (i, r) in known.indexed) 'k$i': r.toJson()},
      if (last != null)
        _metaPath: SourceHealthMeta(
          generatedAt: last,
          rejectedIds: const {'suwayomi:99'},
        ).toJson(),
    });
  }

  final today = DateTime.utc(2026, 12, 29);
  final db = InMemoryRtdb();
  final kv = MemoryKeyValueStore();
  final log = DiagnosticsLog(MemoryBlobStore());
  EvalGate gate = openGate();
  List<RepoExtension> store = [];
  final own = <String, MangaSource>{};
  bool signedIn = true;
  int apkStatus = 200;

  late final runtime = FakeExtensionRuntime(
    handler: (method, args) => switch (method) {
      'trial' => {
        'pkg': 'pkg.a',
        'sources': [
          {'id': '1', 'name': 'One', 'lang': 'en', 'supportsLatest': true},
        ],
      },
      'endTrial' => true,
      _ => throw const ExtensionRuntimeException('odd'),
    },
  );

  SourceEvaluator evaluator() => SourceEvaluator(
    state: EvalState(kv, now: () => today),
    gate: gate,
    measurer: () async => quickMeasurer(gate: gate, now: () => today),
    trials: DeviceTrials(
      runtime: runtime,
      http: FakeKartkaHttp(
        (_) => KartkaResponse(statusCode: apkStatus, bodyBytes: Uint8List(1)),
      ),
    ),
    store: () async => store,
    installed: (id) => own[id],
    reader: () => signedIn ? _Reader(db) : null,
    writer: () => signedIn ? TransportRtdbWriter(() async => db) : null,
    profile: () async => defaultScoringProfile,
    diagnostics: log,
    now: () => today,
  );

  Future<List<SourceHealthRecord>> published() async =>
      parseHealthCollection(await db.get(_root));

  Future<String?> lastLine() async => (await log.entries()).lastOrNull?.error;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final old = DateTime.utc(2026, 12, 20);

  test('checks the store and publishes, once a week', () async {
    final rig =
        _Rig(
            last: old,
            known: [
              named('native:mangadex', origin: 'native', pkg: null),
              named('plugin:x', origin: 'plugin', pkg: null),
              named('suwayomi:gone'),
            ],
          )
          ..store = [
            storeEntry('pkg.own', {'5': 'en'}),
            storeEntry('pkg.bad', {'6': 'en', '99': 'en'}),
          ];
    rig.own['native:mangadex'] = EvalSource(id: 'native:mangadex');
    rig.own['suwayomi:5'] = EvalSource(id: 'suwayomi:5', has: 1);
    rig.own['suwayomi:6'] = EvalSource(id: 'suwayomi:6', has: 11);
    final evaluator = rig.evaluator();
    final seen = <EvalProgress?>[];
    evaluator.progress.addListener(() => seen.add(evaluator.progress.value));

    expect(await evaluator.run(), isTrue);
    final records = await rig.published();
    expect(
      {for (final r in records) r.id},
      {'native:mangadex', 'plugin:x', 'suwayomi:6'},
    );
    final meta = SourceHealthMeta.fromJson(await rig.db.get(_metaPath))!;
    expect(meta.generatedAt, rig.today);
    expect(meta.rejectedIds, {'suwayomi:99', 'suwayomi:5'});
    expect(meta.candidates, 4);
    expect(seen.first, (done: 0, total: 3));
    expect(seen, contains((done: 3, total: 3)));
    expect(seen.last, isNull);
    expect(await rig.kv.entries(), isEmpty);
    expect(rig.runtime.calls, isEmpty);
    expect(
      await rig.lastLine(),
      'checked 3 in 0 min, kept 3, dropped 1, left out 0',
    );
    expect(isUploadedEntry((await rig.log.entries()).single), isFalse);

    expect(await evaluator.run(), isFalse);
    expect(rig.db.writes, 1);
    expect(await evaluator.run(force: true), isTrue);
  });

  test(
    'an extension that is not installed is loaded for the check only',
    () async {
      final rig = _Rig(last: old)
        ..store = [
          storeEntry('pkg.a', {'1': 'en'}),
        ];
      expect(await rig.evaluator().run(), isTrue);
      final calls = [for (final (m, _) in rig.runtime.calls) m];
      expect(calls.first, 'trial');
      expect(calls.last, 'endTrial');
      expect((await rig.published()).single.id, 'suwayomi:1');
    },
  );

  test('one that does not load is a dead source, for now', () async {
    final rig = _Rig(last: old)
      ..apkStatus = 404
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    expect(await rig.evaluator().run(), isTrue);
    final r = (await rig.published()).single;
    expect(r.unreachable, isTrue);
    expect(r.cutReasons, ['unreachable']);
    // Dead again: still not the site's fault.
    expect(await rig.evaluator().run(force: true), isTrue);
    expect(await rig.published(), hasLength(1));
  });

  test('a download that failed without a network runs again', () async {
    final rig = _Rig(last: old)
      ..apkStatus = 500
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    final online = [false, true];
    rig.gate = EvalGate(
      online: () async {
        rig.apkStatus = 200;
        return online.isEmpty || online.removeAt(0);
      },
      networkPause: Duration.zero,
    );
    expect(await rig.evaluator().run(), isTrue);
    expect([for (final (m, _) in rig.runtime.calls) m], contains('trial'));
  });

  test('a run that broke off goes on where it stopped', () async {
    final rig = _Rig(last: old)
      ..store = [
        storeEntry('pkg.a', {'5': 'en', '6': 'en'}),
      ];
    final five = rig.own['suwayomi:5'] = EvalSource(id: 'suwayomi:5');
    final six = rig.own['suwayomi:6'] = EvalSource(id: 'suwayomi:6');
    rig.db.failWith = Exception('HTTP 500 https://x/y.json?auth=SECRET');
    expect(await rig.evaluator().run(), isFalse);
    final line = (await rig.log.entries()).single;
    expect(line.error, startsWith('failed: '));
    expect(line.error, isNot(contains('SECRET')));
    expect(isUploadedEntry(line), isTrue);

    rig.db.failWith = null;
    final first = rig.evaluator();
    first.progress.addListener(() {
      if (first.progress.value?.done == 2) rig.db.failWith = Exception('odd');
    });
    expect(await first.run(), isFalse);
    final asked = five.searches.length + six.searches.length;
    rig.db.failWith = null;
    expect(await rig.evaluator().run(), isTrue);
    expect(five.searches.length + six.searches.length, asked);
    expect(await rig.published(), hasLength(2));
  });

  test('a run cut off inside an extension keeps its checked sources', () async {
    final rig = _Rig(last: old)
      ..store = [
        storeEntry('pkg.a', {'5': 'en', '6': 'en'}),
      ];
    final five = rig.own['suwayomi:5'] = EvalSource(id: 'suwayomi:5');
    final six = rig.own['suwayomi:6'] = EvalSource(id: 'suwayomi:6');
    // Android ends the app while the second source is checked.
    final first = rig.evaluator();
    first.progress.addListener(() {
      if (first.progress.value?.done == 1) {
        rig.gate.screenChanged(readRoutePattern);
      }
    });
    final cut = first.run();
    await pumpEventQueue(times: 2000);
    expect(five.searches, isNotEmpty);
    expect(six.searches, isEmpty);

    final asked = five.searches.length;
    rig.gate = openGate();
    expect(await rig.evaluator().run(), isTrue);
    expect(five.searches, hasLength(asked));
    expect(six.searches, isNotEmpty);
    expect(await rig.published(), hasLength(2));
    cut.ignore();
  });

  test('what kills the app keeps its old record', () async {
    final rig = _Rig(last: old, known: [named('suwayomi:1')])
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    for (var i = 0; i < EvalState.maxTries; i++) {
      await EvalState(rig.kv).begin('pkg.a');
    }
    expect(await rig.evaluator().run(), isTrue);
    expect(rig.runtime.calls, isEmpty);
    expect((await rig.published()).single.uptime, isNull);
    expect(await rig.lastLine(), endsWith('left out 1'));
  });

  test('what was in work when the app died runs last and alone', () async {
    final rig = _Rig(last: old)
      ..store = [
        for (final p in ['pkg.a', 'pkg.b', 'pkg.c']) storeEntry(p, {p: 'en'}),
      ];
    await EvalState(rig.kv).begin('pkg.a');
    await EvalState(rig.kv).begin('pkg.b');
    expect(await rig.evaluator().run(), isTrue);
    final calls = [
      for (final (m, args) in rig.runtime.calls)
        if (m.endsWith('rial')) '$m ${args['pkg'] ?? args}',
    ];
    expect(calls, hasLength(6));
    expect(calls.first, startsWith('trial'));
    expect(calls[calls.length - 3], startsWith('endTrial'));
  });

  test('a built-in source the app does not have is left out', () async {
    final rig =
        _Rig(
            last: old,
            known: [named('native:x', origin: 'native', pkg: null)],
          )
          ..store = [
            storeEntry('pkg.b', {'7': 'pl'}),
          ];
    expect(await rig.evaluator().run(), isTrue);
    expect((await rig.published()).single.id, 'native:x');
  });

  test('without sync, old results or a store nothing runs', () async {
    final none = _Rig(last: old);
    expect(await none.evaluator().run(force: true), isFalse);
    final fresh = _Rig()
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    expect(await fresh.evaluator().run(force: true), isFalse);
    fresh.signedIn = false;
    expect(await fresh.evaluator().run(force: true), isFalse);
    expect(fresh.db.writes, 0);
  });

  test('two runs at once are one', () async {
    final rig = _Rig(last: old)
      ..store = [
        storeEntry('pkg.a', {'5': 'en'}),
      ];
    rig.own['suwayomi:5'] = EvalSource(id: 'suwayomi:5');
    final evaluator = rig.evaluator();
    expect(await Future.wait([evaluator.run(), evaluator.run()]), [true, true]);
    expect(rig.db.writes, 1);
  });

  test('the job runs the check and forgives a cut off extension', () async {
    // Android started the app for the job, without a screen.
    final binding = TestWidgetsFlutterBinding.instance
      ..resetInternalState()
      ..handleAppLifecycleStateChanged(AppLifecycleState.detached);
    addTearDown(binding.resetInternalState);
    final rig = _Rig(last: old)
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    final evaluator = rig.evaluator();
    final job = evaluator.runInJob();
    while (rig.runtime.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    const key = '${EvalState.tryPrefix}pkg.a';
    expect(await rig.kv.get(key), '1');
    await evaluator.stopJob();
    expect(await rig.kv.get(key), isNull);
    await pumpEventQueue();
    expect(rig.db.writes, 0);
    // The next day's job goes on with the same check.
    await evaluator.runInJob();
    await job;
    expect(rig.db.writes, 1);
  });

  test('leaving the app forgives the extension in work', () async {
    final rig = _Rig(last: old)
      ..store = [
        storeEntry('pkg.a', {'1': 'en'}),
      ];
    final binding = TestWidgetsFlutterBinding.instance;
    final run = rig.evaluator().run();
    while (rig.runtime.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    const key = '${EvalState.tryPrefix}pkg.a';
    expect(await rig.kv.get(key), '1');
    [
      AppLifecycleState.resumed,
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await pumpEventQueue();
    expect(await rig.kv.get(key), isNull);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    expect(await run, isTrue);
  });
}
