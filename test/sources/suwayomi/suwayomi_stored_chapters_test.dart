import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';
import 'package:kartka/sources/suwayomi/suwayomi_mappers.dart';
import 'package:kartka/sources/suwayomi/suwayomi_source.dart';

import 'fakes.dart';

/// `storedChapters` reads the server's database (no `fetchChapters`, which
/// makes the server ask the site: 4-15 s on MangaFire, 2d26b6d5).
void main() {
  test('storedChapters asks for rows, not a site refresh', () async {
    final operations = <String>[];
    final http = FakeKartkaHttp((request) {
      final body = jsonDecode(request.body!) as Map<String, Object?>;
      operations.add(body['operationName']! as String);
      final data = switch (body['operationName']) {
        'KartkaMangaId' => {
          'mangas': {
            'nodes': [
              {'id': 7},
            ],
          },
        },
        'KartkaStoredChapters' => {
          'chapters': {
            'nodes': [
              for (var n = 1; n <= 3; n++)
                {
                  'id': n,
                  'url': '/c/$n',
                  'name': 'Ch. $n',
                  'chapterNumber': n.toDouble(),
                  'uploadDate': '1790429088000',
                  'scanlator': null,
                  'sourceOrder': n,
                },
            ],
          },
        },
        _ => <String, Object?>{},
      };
      return FakeKartkaHttp.text(jsonEncode({'data': data}));
    });
    final source = SuwayomiSource(
      info: const SuwayomiSourceInfo(
        serverId: mangadexEn,
        ref: SourceRef(
          id: 'suwayomi:$mangadexEn',
          name: 'MangaDex',
          lang: 'en',
          origin: SourceOrigin.suwayomi,
        ),
        supportsLatest: true,
      ),
      client: SuwayomiClient(http: http, settings: () => fixtureSettings),
      settings: () => fixtureSettings,
    );
    final chapters = await source.storedChapters('/manga/1');
    expect(chapters.map((c) => c.url), ['/c/3', '/c/2', '/c/1']);
    expect(operations, ['KartkaMangaId', 'KartkaStoredChapters']);
    final body = bodies(http).last;
    expect(body['query'], isNot(contains('fetchChapters')));
    expect(body['variables'], {'id': 7});
  });
}
