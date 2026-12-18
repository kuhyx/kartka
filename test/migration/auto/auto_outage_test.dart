import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/candidates/migration_candidate.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';
import '../walk/walk_fakes.dart';

/// A search that times out, drops its connection or is rate-limited is an
/// outage like no DNS (2209b3d8): no report, and the run is not counted.
void main() {
  test('timeouts, dropped connections and rate limits are outages', () {
    for (final err in [
      TimeoutException('Future not completed', const Duration(seconds: 15)),
      'ClientException: Connection closed before full header was received',
      'HandshakeException: Connection terminated during handshake',
      'java.net.SocketTimeoutException: timeout',
      'SuwayomiException: Too many requests, please try again in 9 seconds.',
      'KartkaHttpException(429, https://x.org)',
      "Failed host lookup: 'x.org'",
    ]) {
      expect(isSearchOutage(err), isTrue, reason: '$err');
    }
    for (final err in [
      'HTTP error 400',
      'SuwayomiException: Cloudflare bypass currently disabled',
      'FormatException: Unexpected character',
    ]) {
      expect(isSearchOutage(err), isFalse, reason: err);
    }
  });

  test('the miss line carries the search error, cut short', () {
    String line(Object? err) => describe(
      EntryCandidates(
        wanted: const MangaFacts(title: 'T'),
        lanes: [(source: ScriptedSource('a'), state: LaneState.failed)],
        best: const [],
        searchError: err,
      ),
    );
    expect(line(null), 'lanes: a=failed | best: none | known: title only');
    expect(line(StateError('x')), endsWith(' | error: Bad state: x'));
    final long = line(StateError('y' * 300));
    expect(long, endsWith('y...'));
    expect(long.split(' | error: ').last, hasLength(160));
  });

  late WalkWorld w;
  late MemoryBlobStore diag;
  late MemoryKeyValueStore local;
  setUp(() {
    w = WalkWorld();
    diag = MemoryBlobStore();
    local = MemoryKeyValueStore();
  });

  AutoMigrator make() => AutoMigrator(
    deps: () => w.world.deps,
    inputs: MigrationInputs(
      records: () async => w.records,
      sources: () async => const [],
    ),
    sources: () async => w.installed,
    local: local,
    log: DiagnosticsLog(diag),
    timeout: const Duration(milliseconds: 20),
  );

  test(
    'every search timing out files no report, the run not counted',
    () async {
      await w.world.add('Sea', sourceId: 'gone');
      w.best.gate = Completer<void>();
      w.good.gate = Completer<void>();
      final run = await make().run();
      expect((run.moved, run.missed), (0, 1));
      final logged = await DiagnosticsLog(diag).entries();
      expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
      final miss = logged
          .singleWhere((e) => e.error.startsWith('missed '))
          .error;
      expect(miss, contains('$offlineCause |'));
      expect(miss, contains('| error: TimeoutException'));
      expect(await local.get(autoMigrateLastRunKey), isNull);
    },
  );

  test('every search rate-limited files no report', () async {
    await w.world.add('Sea', sourceId: 'gone');
    w.best.searchError = StateError('HTTP error 429');
    w.good.searchError = StateError('HTTP error 429');
    await make().run();
    final logged = await DiagnosticsLog(diag).entries();
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
  });

  test('a lookup that times out is an outage, not an error', () async {
    await w.world.add('Sea', sourceId: 'gone');
    final auto = AutoMigrator(
      deps: () => w.world.deps,
      inputs: MigrationInputs(
        records: () async => w.records,
        sources: () async => const [],
      ),
      sources: () async => w.installed,
      stored: (_) async => throw TimeoutException('slow'),
      local: local,
      log: DiagnosticsLog(diag),
    );
    await auto.run();
    final logged = await DiagnosticsLog(diag).entries();
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
    expect(await local.get(autoMigrateLastRunKey), isNull);
  });
}
