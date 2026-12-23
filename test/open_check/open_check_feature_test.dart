import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/open_check/open_check.dart';
import 'package:kartka/open_check/open_check_feature.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_platform.dart';

import '../migration/fakes.dart';
import '../sources/local/zip_builder.dart' show tinyPng;

class _Source extends ScriptedSource {
  new() : super('own') {
    chapterLists['m'] = chaptersOf('m', [2, 1]);
  }

  @override
  Future<List<PageRef>> pages(String chapterUrl) async => [
    PageRef(index: 0, imageUrl: 'https://own.test/$chapterUrl.png'),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a request opens the library through the app services', () async {
    final platform = memoryPlatform(
      http: FakeKartkaHttp(
        (_) => KartkaResponse(statusCode: 200, bodyBytes: tinyPng),
      ),
    );
    final registry = KartkaRegistry.build(platform, [
      (env) => openCheckFeature(env, pace: Duration.zero),
      (env) => KartkaFeature(
        id: 'library',
        services: [
          LibraryRepositories(env.platform.kv, decorators: () => const []),
          StaticSourceProvider([_Source()]),
        ],
      ),
    ]);
    await registry.maybe<LibraryRepositories>()!.library.upsert(
      LibraryEntry(
        key: 'own|m',
        sourceId: 'own',
        mangaUrl: 'm',
        title: 'One',
        addedAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
    await platform.diagnostics.put(
      OpenCheck.requestKey,
      utf8.encode('{"id":"1"}'),
    );
    for (final task in registry.all<LibraryStartTask>()) {
      await task.start();
    }
    final report = utf8.decode(
      (await platform.diagnostics.get(OpenCheck.reportKey))!,
    );
    expect(report, contains('"chapter":"m/1","pages":1,"host":"own.test"'));
    expect(report, endsWith('{"done":true}\n'));
  });
}
