import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/auto/auto_misses.dart';
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/candidates/candidate_finder.dart';
import 'package:kartka/migration/candidates/migration_candidate.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';
import '../walk/walk_fakes.dart';

const _dns =
    "ClientException with SocketException: Failed host lookup: 'x.org'";

final _entry = LibraryEntry(
  key: mangaKeyOf('old', '/sea'),
  sourceId: 'old',
  mangaUrl: '/sea',
  title: 'Sea',
  addedAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2025),
);

/// A run the phone being offline ended (2209b3d8) is no fault to file and no
/// run to count: every search failed on DNS, the next start tries again.
void main() {
  test('the finder keeps the first search error', () async {
    final a = ScriptedSource('a')..searchError = Exception(_dns);
    final b = ScriptedSource('b')..searchError = StateError('other');
    final found = await CandidateFinder([a, b]).find(_entry);
    expect(found.lanes.map((l) => l.state), [
      LaneState.failed,
      LaneState.failed,
    ]);
    expect('${found.searchError}', contains('Failed host lookup'));
  });

  test('every search failing on the environment is the offline cause', () {
    String cause(Object? err, List<LaneState> lanes) => (pickTarget(
      EntryCandidates(
        wanted: const MangaFacts(title: 'T'),
        lanes: [for (final s in lanes) (source: ScriptedSource('a'), state: s)],
        best: const [],
        searchError: err,
      ),
    ) as AutoMiss).cause;
    const failed = [LaneState.failed, LaneState.failed];
    expect(cause(Exception(_dns), failed), offlineCause);
    expect(cause(StateError('HTTP error 400'), failed), 'every search failed');
    expect(cause(null, failed), 'every search failed');
    expect(
      cause(Exception(_dns), [LaneState.failed, LaneState.empty]),
      'no title match on any source',
    );
    expect(autoMissFaults, isNot(contains(offlineCause)));
  });

  late WalkWorld w;
  late MemoryKeyValueStore local;
  late MemoryBlobStore diag;
  setUp(() {
    w = WalkWorld();
    local = MemoryKeyValueStore();
    diag = MemoryBlobStore();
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
  );

  test('an offline run files no report and does not mark itself run', () async {
    await w.world.add('Sea', sourceId: 'gone');
    w.best.searchError = Exception(_dns);
    w.good.searchError = Exception(_dns);
    final run = await make().run();
    expect((run.moved, run.missed), (0, 1));
    final logged = await DiagnosticsLog(diag).entries();
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
    expect(logged.first.error, contains('$offlineCause |'));
    expect(await local.get(autoMigrateLastRunKey), isNull);
    expect((await readAutoMisses(local)).values, [offlineCause]);
  });

  test('a lookup that throws on the environment is offline too', () async {
    await w.world.add('Sea', sourceId: 'gone');
    final auto = AutoMigrator(
      deps: () => w.world.deps,
      inputs: MigrationInputs(
        records: () async => w.records,
        sources: () async => const [],
      ),
      sources: () async => w.installed,
      stored: (_) async => throw Exception(_dns),
      local: local,
      log: DiagnosticsLog(diag),
    );
    await auto.run();
    final logged = await DiagnosticsLog(diag).entries();
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
    expect(await local.get(autoMigrateLastRunKey), isNull);
  });

  test('a real search failure is still reported and the run counted', () async {
    await w.world.add('Sea', sourceId: 'gone');
    w.best.searchError = StateError('HTTP error 400');
    w.good.searchError = StateError('HTTP error 400');
    await make().run();
    final logged = await DiagnosticsLog(diag).entries();
    expect(
      logged.singleWhere((e) => e.kind == autoMigrateFailKind).error,
      'AutoMigrate could not move 1 of 1 entries (no title 0, weak 0, '
      'no chapters 0, searches failed 1, no target sources 0, errors 0)',
    );
    expect(await local.get(autoMigrateLastRunKey), isNotNull);
  });
}
