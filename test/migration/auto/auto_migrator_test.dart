import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

import '../fakes.dart';
import '../walk/walk_fakes.dart';

const _about = 'A pirate crew sails the grand line hunting treasure';

class _Updater extends ChangeNotifier implements LibraryUpdater {
  @override
  UpdateProgress? progress;

  @override
  Future<UpdateSummary> updateAll() => throw UnimplementedError();

  void cycle() {
    progress = const UpdateProgress(0, 1);
    notifyListeners();
    progress = null;
    notifyListeners();
  }
}

class _Lookup implements TitleLookup {
  new(this.answers);

  final Map<String, List<TitleInfo>> answers;

  @override
  Future<List<TitleInfo>> lookup(String title) async =>
      answers[title] ?? const [];
}

class _Auto {
  final w = WalkWorld();
  final local = MemoryKeyValueStore();
  final diag = MemoryBlobStore();
  final stored = <MangaKey, DupeFacts>{};
  final ticks = StreamController<void>();
  List<MangaSource>? listed;
  TitleLookup? lookup;
  DateTime now = DateTime.utc(2026, 12, 7, 10);

  AutoMigrator make({LibraryUpdater? updater}) => AutoMigrator(
    deps: () => w.world.deps,
    inputs: MigrationInputs(
      records: () async => w.records,
      sources: () async => const [],
      meta: () async => SourceHealthMeta(rejectedIds: w.rejected),
      flagOf: (id) => w.flags[id],
    ),
    sources: () async => listed ?? w.installed,
    stored: (key) async => stored[key],
    lookup: () => lookup,
    local: local,
    updater: () => updater,
    log: DiagnosticsLog(diag),
    ticks: ticks.stream,
    clock: () => now,
  );

  Future<List<DiagnosticEntry>> logged() => DiagnosticsLog(diag).entries();

  /// [title] on `old`, offered by [src] with the same facts, [count]
  /// chapters, newest upload [newest].
  void offer(
    ScriptedSource src,
    String title, {
    int count = 3,
    DateTime? newest,
  }) => src.offerFull(
    title,
    title,
    '/${src.ref.id}/$title',
    authors: const ['Oda'],
    description: _about,
    chapterCount: count,
    newest: newest,
  );

  void ownFacts(String title) => w.old
    ..detailMap['/$title'] = MangaDetails(
      sourceId: 'old',
      url: '/$title',
      title: title,
      authors: const ['Oda'],
      description: _about,
    )
    ..chapterLists['/$title'] = chaptersOf('/$title', [1, 2, 3]);
}

void main() {
  late _Auto a;

  setUp(() => a = _Auto());

  test('moves a cut entry to the strong match with more chapters', () async {
    await a.w.world.add('Sea');
    a
      ..ownFacts('Sea')
      ..offer(a.w.best, 'Sea')
      ..offer(a.w.good, 'Sea', count: 5);
    final run = await a.make().run();
    expect((run.moved, run.missed, run.skipped), (1, 0, null));
    final left = (await a.w.world.entries()).values.single;
    expect((left.sourceId, left.mangaUrl), ('good', '/good/Sea'));
    expect(await a.w.world.backups.list(''), isNotEmpty);
    final log = await a.logged();
    expect(log.map((e) => e.kind).toSet(), {autoMigrateKind});
    expect(log.every((e) => !isUploadedEntry(e)), isTrue);
  });

  group('a cut spare source', () {
    late ScriptedSource spare;

    setUp(() async {
      spare = ScriptedSource('spare', name: 'Spare Site');
      a.w
        ..installed = [...a.w.installed, spare]
        ..records = [
          ...a.w.records,
          const SourceHealthRecord(
            id: 'spare',
            name: 'Spare Site',
            rank: 8,
            verdict: HealthVerdict.cut,
          ),
        ];
      await a.w.world.add('Sea');
      a
        ..ownFacts('Sea')
        ..offer(spare, 'Sea', count: 5);
    });

    test('takes an entry whose own source lists no chapter now', () async {
      a.w.old.chapterLists['/Sea'] = const [];
      expect((await a.make().run()).moved, 1);
      final left = (await a.w.world.entries()).values.single;
      expect((left.sourceId, left.mangaUrl), ('spare', '/spare/Sea'));
      // Read there, it stays: the spare lists its chapters.
      expect((await a.make().run()).moved, 0);
    });

    test('takes none that can still be read, or that a healthy source '
        'has', () async {
      expect((await a.make().run()).moved, 0);
      a.w.old.chapterLists['/Sea'] = const [];
      a.offer(a.w.good, 'Sea');
      expect((await a.make().run()).moved, 1);
      expect((await a.w.world.entries()).values.single.sourceId, 'good');
    });
  });

  test('a no-source entry moves first, on its stored facts', () async {
    final gone = await a.w.world.add('Gone', sourceId: 'gone');
    await a.w.world.add('Sea');
    a
      ..ownFacts('Sea')
      ..offer(a.w.best, 'Sea')
      ..offer(a.w.best, 'Gone')
      ..stored[gone.key] = (
        details: const MangaDetails(
          sourceId: 'gone',
          url: '/Gone',
          title: 'Gone',
          authors: ['Oda'],
          description: _about,
        ),
        chapters: chaptersOf('/Gone', [1, 2, 3]),
        readUrls: const {},
      );
    expect((await a.make().run()).moved, 2);
    final moves = (await a.logged()).map((e) => e.error).toList();
    expect(moves.first, startsWith('moved "Gone" from gone (notInstalled)'));
    expect(moves[1], startsWith('moved "Sea"'));
  });

  test('misses are logged on the device; no match files no report', () async {
    await a.w.world.add('Lost', sourceId: 'gone');
    await a.w.world.add('Gone too', sourceId: 'gone');
    a.offer(a.w.best, 'Lost');
    final run = await a.make().run();
    expect((run.moved, run.missed), (0, 2));
    expect((await a.w.world.entries()).values.map((e) => e.sourceId).toSet(), {
      'gone',
    });
    final logged = await a.logged();
    final lines = [
      for (final e in logged)
        if (e.kind == autoMigrateKind) e.error,
    ];
    expect(
      lines,
      contains(
        startsWith(
          'missed "Lost" off gone (notInstalled): only weak matches | '
          'lanes: Best Site=found Good Site=empty',
        ),
      ),
    );
    expect(
      lines,
      contains(
        startsWith(
          'missed "Gone too" off gone (notInstalled): '
          'no title match on any source',
        ),
      ),
    );
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
    expect(
      isUploadedEntry(logged.firstWhere((e) => e.error == lines.first)),
      isFalse,
    );
    expect(await a.w.world.backups.list(''), isEmpty);
    final keys = (await a.w.world.entries()).values.map((e) => e.key);
    expect(
      (await readAutoMisses(a.local)).values,
      unorderedEquals(['only weak matches', 'no title match on any source']),
    );
    expect(await reviewKeys(a.local, keys), hasLength(1));
  });

  test('an entry only its installed own source has is no reported miss, '
      'and its source is a sole home', () async {
    await a.w.world.add('Alone');
    a.ownFacts('Alone');
    await a.w.world.add('Gone too', sourceId: 'gone');
    final run = await a.make().run();
    expect((run.moved, run.missed), (0, 1));
    final logged = await a.logged();
    expect(logged.where((e) => e.kind == autoMigrateFailKind), isEmpty);
    expect(
      [
        for (final e in logged)
          if (e.kind == autoMigrateKind) e.error,
      ],
      contains('run: 2 to move, moved 0, missed 1, only on their own source 1'),
    );
    expect(
      (await readAutoMisses(a.local)).values,
      unorderedEquals([ownOnlyCause, noTitleCause]),
    );
    expect(await soleHomeSources(a.local), {'old', 'gone'});
  });

  test('a stored miss list that is not JSON reads as none', () async {
    expect(await readAutoMisses(a.local), isEmpty);
    await a.local.set(autoMigrateMissesKey, '{');
    expect(await readAutoMisses(a.local), isEmpty);
    await a.local.set(autoMigrateMissesKey, '[1]');
    expect(await readAutoMisses(a.local), isEmpty);
    await a.local.set(
      autoMigrateMissesKey,
      '{"k": 1, "j": "only weak matches"}',
    );
    expect(await readAutoMisses(a.local), {'j': 'only weak matches'});
  });

  test('a lookup gives a dead entry its English name', () async {
    await a.w.world.add('Uso Senpai', sourceId: 'gone');
    a.w.best.offerFull(
      'Uso Senpai',
      'Fake Senpai',
      '/best/fake',
      authors: const ['Oda'],
      description: _about,
      chapterCount: 3,
    );
    expect((await a.make().run()).moved, 0);
    a.lookup = _Lookup({
      'Uso Senpai': [
        (
          title: 'Uso Senpai',
          altTitles: const ['Fake Senpai'],
          authors: const ['Oda'],
          description: _about,
          coverUrl: null,
        ),
      ],
    });
    expect((await a.make().run()).moved, 1);
    expect((await a.w.world.entries()).values.single.mangaUrl, '/best/fake');
  });

  test('skips without records, unlisted sources or most missing', () async {
    await a.w.world.add('Sea', sourceId: 'gone');
    a.w.records = const [];
    expect((await a.make().run()).skipped, 'no health records');
    a
      ..w.records = WalkWorld().records
      ..listed = const [];
    expect((await a.make().run()).skipped, 'sources not listed');
    a.listed = null;
    for (var i = 0; i < 11; i++) {
      await a.w.world.add('t$i', sourceId: 'gone');
    }
    expect((await a.make().run()).skipped, 'most sources missing');
    expect(
      (await a.logged())
          .where((e) => e.kind == autoMigrateFailKind)
          .single
          .error,
      'AutoMigrate skipped the run: 12 of 12 entries look not installed',
    );
  });

  test('a failed backup moves nothing', () async {
    final b = _Auto();
    final w = WalkWorld(backups: BrokenBlobStore());
    final auto = AutoMigrator(
      deps: () => w.world.deps,
      inputs: MigrationInputs(
        records: () async => w.records,
        sources: () async => const [],
      ),
      sources: () async => w.installed,
      local: b.local,
      log: DiagnosticsLog(b.diag),
    );
    await w.world.add('Sea');
    w.strong('Sea');
    expect((await auto.run()).skipped, 'backup failed');
    expect((await w.world.entries()).values.single.sourceId, 'old');
  });

  test('a throwing run is reported, not rethrown', () async {
    final auto = AutoMigrator(
      deps: () => a.w.world.deps,
      inputs: MigrationInputs(
        records: () async => throw StateError('feed broke'),
        sources: () async => const [],
      ),
      sources: () async => a.w.installed,
      local: a.local,
      log: DiagnosticsLog(a.diag),
    );
    expect((await auto.run()).skipped, 'failed');
    expect((await a.logged()).single.error, contains('feed broke'));
  });

  test('an entry that throws is a miss; the run goes on', () async {
    await a.w.world.add('Sea');
    a.stored.clear();
    final auto = AutoMigrator(
      deps: () => a.w.world.deps,
      inputs: MigrationInputs(
        records: () async => a.w.records,
        sources: () async => const [],
      ),
      sources: () async => a.w.installed,
      stored: (_) async => throw StateError('store broke'),
      local: a.local,
      log: DiagnosticsLog(a.diag),
    );
    final run = await auto.run();
    expect((run.moved, run.missed), (0, 1));
    final logged = await a.logged();
    expect(logged.first.error, endsWith('error | Bad state: store broke'));
    final fail = logged.singleWhere((e) => e.kind == autoMigrateFailKind);
    expect(
      fail.error,
      'AutoMigrate could not move 1 of 1 entries (no title 0, weak 0, '
      'no chapters 0, searches failed 0, no target sources 0, errors 1)',
    );
    expect(fail.stack, [autoMigrateFrame]);
    expect(isUploadedEntry(fail), isTrue);
  });

  test('start, update runs and ticks follow the 6 h gate', () async {
    final updater = _Updater();
    final auto = a.make(updater: updater);
    await auto.start();
    await auto.start();
    final first = await a.local.get(autoMigrateLastRunKey);
    expect(first, isNotNull);
    a.now = a.now.add(const Duration(hours: 1));
    updater.cycle();
    await auto.idle;
    expect(await a.local.get(autoMigrateLastRunKey), first);
    // A source installed since then: an entry may have a home there now.
    await a.local.set(autoMigrateSourcesKey, 'gone');
    updater.cycle();
    await pumpEventQueue();
    await auto.idle;
    final early = await a.local.get(autoMigrateLastRunKey);
    expect(early, isNot(first));
    expect(await a.local.get(autoMigrateSourcesKey), startsWith('gone\n'));
    updater.cycle();
    await pumpEventQueue();
    await auto.idle;
    expect(await a.local.get(autoMigrateLastRunKey), early);
    a.now = a.now.add(autoMigrateEvery);
    a.ticks.add(null);
    await pumpEventQueue();
    await auto.idle;
    expect(await a.local.get(autoMigrateLastRunKey), isNot(first));
    final second = await a.local.get(autoMigrateLastRunKey);
    a.now = a.now.add(autoMigrateEvery);
    updater.cycle();
    await pumpEventQueue();
    await auto.idle;
    expect(await a.local.get(autoMigrateLastRunKey), isNot(second));
  });
}
