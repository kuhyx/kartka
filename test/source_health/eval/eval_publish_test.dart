import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/source_health/eval/eval_catalog.dart';
import 'package:kartka/source_health/eval/eval_publish.dart';
import 'package:kartka/source_health/feed/rtdb_feed.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/scoring/profile.dart';

import 'eval_fakes.dart';

void main() {
  test('the update holds every record, drops the rest and adds up the '
      'rejected', () {
    final update = publishUpdate(
      (
        records: [named('native:mangadex', origin: 'native')],
        rejected: {'suwayomi:2'},
      ),
      oldKeys: ['5b4d8a0f2f5dab1a', 'old'],
      old: const SourceHealthMeta(rejectedIds: {'suwayomi:1'}),
      profile: defaultScoringProfile,
      candidates: 9,
      at: DateTime.utc(2026, 12, 29, 14, 5, 7),
    );
    const root = RtdbSourceHealthFeed.path;
    expect(update, containsPair('$root/old', null));
    // sha1 of the id, as the feed's keys always were.
    final record = update.entries.singleWhere(
      (e) => e.key.startsWith('$root/') && e.value != null,
    );
    expect(record.key, matches('^$root/[0-9a-f]{40}\$'));
    expect(SourceHealthRecord.fromJson(record.value)!.id, 'native:mangadex');
    final raw = update[RtdbSourceHealthFeed.metaPath]! as Map<String, Object?>;
    expect(raw['rejected'], 2);
    final meta = SourceHealthMeta.fromJson(raw)!;
    expect(meta.runId, 'phone-2026-12-29T14:05');
    expect(meta.generatedAt, DateTime.utc(2026, 12, 29, 14, 5, 7));
    expect((meta.candidates, meta.tested), (9, 1));
    expect(meta.rejectedIds, {'suwayomi:1', 'suwayomi:2'});
  });

  test('a record that stays is written over its old self', () {
    const root = RtdbSourceHealthFeed.path;
    Map<String, Object?> publish(Iterable<String> old) => publishUpdate(
      (records: [named('a')], rejected: const {}),
      oldKeys: old,
      old: const SourceHealthMeta(),
      profile: defaultScoringProfile,
      candidates: 1,
      at: DateTime.utc(2026),
    );
    final key = publish(const []).keys
        .firstWhere((k) => k.startsWith('$root/'));
    expect(publish([key.substring(root.length + 1)])[key], isNotNull);
  });

  test('checks built-in sources and the store in our languages, one unit '
      'per extension', () {
    final units = evalUnits(
      known: [
        named('native:mangadex', origin: 'native', pkg: null),
        named('plugin:x', origin: 'plugin', pkg: null),
        const SourceHealthRecord(
          id: 'suwayomi:1',
          name: 'Known name',
          origin: 'suwayomi',
          unreachable: true,
        ),
        // Not in the store any more.
        named('suwayomi:77'),
      ],
      store: [
        storeEntry('pkg.a', {'1': 'en', '2': 'ja', '3': 'pl', '4': 'all'}),
        storeEntry('pkg.b', {'5': 'pl'}),
        storeEntry('pkg.c', {'6': 'en'}),
      ],
      rejected: {'suwayomi:4', 'suwayomi:6'},
    );
    expect(
      [for (final u in units) u.sources.map((s) => s.id).join(',')],
      ['native:mangadex', 'suwayomi:1,suwayomi:2'],
    );
    expect(units.first.entry, isNull);
    final [known, fresh] = units.last.sources;
    expect(units.last.entry!.pkg, 'pkg.a');
    expect((known.name, known.pkg), ('Known name', 'pkg.a'));
    expect(known.unreachable, isTrue);
    expect((fresh.name, fresh.lang), ('Name of pkg.a', 'ja'));
    expect(fresh.availability!.keiyoushi, isTrue);
    expect(fresh.unreachable, isFalse);
  });
}
