import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';
import '../walk/walk_fakes.dart';

/// A source that notes when it is searched.
class _Timed extends ScriptedSource {
  new(super.id, this.now);

  final DateTime Function() now;
  final searches = <DateTime>[];

  @override
  Future<SearchPage> search(String query, int page) {
    searches.add(now());
    return super.search(query, page);
  }
}

/// A run started with the app searched MangaFire while the user tapped a
/// chapter 4 s later, and page 1 waited behind it (0e89adae).
void main() {
  test('a run searches no source until 10 s after the last touch', () {
    fakeAsync((async) {
      final start = DateTime.utc(2026);
      final now = async.getClock(start).now;
      final w = WalkWorld();
      final quiet = UserQuiet(now: now);
      final source = _Timed('good', now);
      w.world.add('Sea').ignore();
      async.flushMicrotasks();
      final auto = AutoMigrator(
        deps: () => w.world.deps,
        inputs: MigrationInputs(
          records: () async => w.records,
          sources: () async => const [],
        ),
        sources: () async => [w.old, source],
        quiet: () => quiet,
        local: MemoryKeyValueStore(),
      );
      AutoRun? ended;
      auto.run().then((r) => ended = r).ignore();
      async.elapse(const Duration(seconds: 4));
      quiet.touched();
      async.elapse(const Duration(minutes: 3));
      expect(source.searches, isNotEmpty);
      expect(
        source.searches.first.difference(start),
        greaterThanOrEqualTo(const Duration(seconds: 14)),
      );
      expect(ended, isNotNull);
    });
  });
}
