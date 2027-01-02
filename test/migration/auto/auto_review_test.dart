import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/migration/auto/auto_misses.dart';
import 'package:kartka/migration/auto/auto_review.dart';
import 'package:kartka/migration/migration_feature.dart';
import 'package:kartka/migration/walk/walk_screen.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/source_health_feature.dart';
import 'package:kartka/sync/rtdb_reader.dart';
import 'package:material_ui/material_ui.dart';

import '../../source_health/ui/harness.dart';
import '../fakes.dart';

final MangaKey _key = mangaKeyOf('old', '/op');

/// The real source-health and migration parts over memory stores: the
/// library holds One Piece on a cut source, `best` offers it.
Future<KartkaRegistry> _registry(MemoryKeyValueStore kv) async {
  final repos = LibraryRepositories(
    MemoryKeyValueStore(),
    decorators: () => const [],
  );
  await repos.library.upsert(
    LibraryEntry(
      key: _key,
      sourceId: 'old',
      mangaUrl: '/op',
      title: 'One Piece',
      addedAt: DateTime.utc(2025),
      updatedAt: DateTime.utc(2025),
    ),
  );
  final best = ScriptedSource('best', name: 'Best Site')
    ..offer('One Piece', 'One Piece', '/best/op');
  const records = [
    SourceHealthRecord(
      id: 'best',
      name: 'Best Site',
      rank: 1,
      verdict: HealthVerdict.keep,
    ),
    SourceHealthRecord(
      id: 'old',
      name: 'Old Site',
      rank: 2,
      verdict: HealthVerdict.cut,
    ),
  ];
  return KartkaRegistry.build(memoryPlatform(kv: kv), [
    sourceHealthFeature,
    migrationFeature,
    (_) => KartkaFeature(
      id: 'deps',
      services: [
        repos,
        InMemoryRtdbReader({
          'source_health': {for (final r in records) r.id: r.toJson()},
        }),
        StaticSourceProvider([ScriptedSource('old', name: 'Old Site'), best]),
      ],
    ),
  ]);
}

Future<void> _pump(WidgetTester t, KartkaRegistry r) async {
  tallSurface(t);
  final tiles = r.settingsTiles;
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (c, _) =>
            Scaffold(body: Column(children: [for (final b in tiles) b(c)])),
      ),
      ...r.routes,
    ],
  );
  addTearDown(router.dispose);
  await t.pumpWidget(
    MaterialApp.router(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      routerConfig: router,
    ),
  );
  await _settle(t);
}

/// Spinners never settle, so pump a while instead.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('the tile counts the weak misses and opens their walk', (
    t,
  ) async {
    final kv = MemoryKeyValueStore();
    await saveAutoMisses(kv, {
      _key: 'only weak matches',
      'gone': 'only weak matches',
    });
    final r = await _registry(kv);
    await _pump(t, r);
    expect(find.text('1'), findsOne);
    await expectWcagAaa(t);
    await t.tap(find.byIcon(Icons.rule));
    await _settle(t);
    expect(find.byType(MigrationWalkScreen), findsOne);
    expect(find.text('Old Site'), findsOne);
    expect(find.byKey(const ValueKey('candidate-/best/op')), findsOne);
    await expectWcagAaa(t);
  });

  testWidgets('no tile without misses to review', (t) async {
    final kv = MemoryKeyValueStore();
    await saveAutoMisses(kv, {_key: 'no title match on any source'});
    await _pump(t, await _registry(kv));
    expect(find.byType(AutoReviewTile), findsOne);
    expect(find.byIcon(Icons.rule), findsNothing);
  });
}
