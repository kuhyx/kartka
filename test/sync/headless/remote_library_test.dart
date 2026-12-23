import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/sync/headless/remote_library.dart';
import 'package:kartka/sync/rtdb_transport.dart';
import 'package:kartka/sync/wire/wire.dart';

import '../device_harness.dart';

LibraryEntry _entry(int n, String title) => LibraryEntry(
  key: mangaKeyOf('mangadex', '/manga/$n'),
  sourceId: 'mangadex',
  mangaUrl: '/manga/$n',
  title: title,
  coverUrl: 'https://c/$n.jpg',
  addedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  late InMemoryRtdb db;
  late Device phone;
  late RemoteLibrary cli;

  setUp(() async {
    db = InMemoryRtdb();
    phone = await Device.create('phone', db);
    cli = RemoteLibrary(db, deviceId: 'cli', now: () => DateTime.utc(2026));
    await phone.library.upsert(_entry(1, 'Fish'));
    await phone.library.upsert(_entry(2, 'Fish Girl'));
    await phone.library.upsert(_entry(3, 'demon King'));
    await phone.poll();
  });
  tearDown(() => phone.dispose());

  Future<List<String>> onPhone() async {
    await phone.poll();
    return [
      for (final e in await phone.library.watch().first)
        if (!e.removed) e.title,
    ]..sort();
  }

  Future<List<String>> titles({bool removed = false}) async => [
    for (final e in await cli.entries(removed: removed)) e.title,
  ];

  test('lists by title, whatever its case', () async {
    expect(await titles(), ['demon King', 'Fish', 'Fish Girl']);
    expect(await titles(removed: true), isEmpty);
  });

  test('a removed entry leaves the phone, and restore brings it back whole, '
      "though this tool's clock is behind the phone's", () async {
    await cli.setRemoved(await cli.find(['fish', 'demon']), removed: true);
    expect(await titles(removed: true), ['demon King', 'Fish']);
    expect(await onPhone(), ['Fish Girl']);

    await cli.setRemoved(
      await cli.find(['mangadex|/manga/1'], removed: true),
      removed: false,
    );
    expect(await onPhone(), ['Fish', 'Fish Girl']);
    final back = (await cli.find(['fish'])).single;
    expect(back.coverUrl, 'https://c/1.jpg');
    expect(back.addedAt, DateTime.utc(2026));
  });

  test('the phone is told which entries changed, one revision each', () async {
    for (final title in ['fish', 'demon']) {
      await cli.setRemoved(await cli.find([title]), removed: true);
    }
    expect(await db.get('revs/cli'), '2');
    final demon = mangaKeyOf('mangadex', '/manga/3');
    expect(await db.get('log/cli/r2'), libraryPath(demon));
  });

  test('removing what is removed already writes nothing', () async {
    final fish = await cli.find(['fish']);
    await cli.setRemoved(fish, removed: true);
    final writes = db.writes;
    await cli.setRemoved(fish, removed: true);
    expect(db.writes, writes);
  });

  test('a name that fits none or several entries is refused', () async {
    await expectLater(
      cli.find(['demon', 'nope']),
      throwsA(
        isA<RemoteLibraryException>().having(
          (e) => '$e',
          'text',
          contains('"nope"'),
        ),
      ),
    );
    await expectLater(
      cli.find(['i']),
      throwsA(
        isA<RemoteLibraryException>().having(
          (e) => '$e',
          'text',
          allOf(contains('3 entries'), contains('mangadex|/manga/1')),
        ),
      ),
    );
  });

  test('an entry that is gone from the database is refused', () async {
    await expectLater(
      cli.setRemoved([_entry(9, 'Ghost')], removed: true),
      throwsA(isA<RemoteLibraryException>()),
    );
    expect(await db.get('revs/cli'), isNull);
  });
}
