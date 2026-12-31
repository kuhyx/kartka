import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/download_repository.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/downloads/downloads_feature.dart';
import 'package:kartka/downloads/keys.dart';
import 'package:kartka/downloads/queue/download_task.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/platform/platform.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';
import 'service_harness.dart';

KartkaFeature _extras(KartkaEnv env) => KartkaFeature(
  id: 'test-extras',
  services: [
    StaticSourceProvider([FakeSource()]),
    LibraryRepositories(env.platform.kv, decorators: () => const []),
  ],
);

void main() {
  test('a failed download is logged with its source', () async {
    final log = DiagnosticsLog(MemoryBlobStore());
    downloadFailureReporter(log)(
      DownloadTask(
        mangaKey: 'mangadex|/m/1',
        chapter: const ChapterInfo(url: '/c/1', name: 'Ch. 1'),
        enqueuedAt: DateTime.utc(2026),
      ),
      StateError('HTTP 503'),
      StackTrace.empty,
    );
    final e = (await log.entries()).single;
    expect((e.kind, e.sourceId), ('downloads.failed', 'mangadex'));
  });

  late KartkaPlatform platform;
  late KartkaRegistry registry;

  setUp(() {
    final http = FakeKartkaHttp(
      (r) => KartkaResponse(
        statusCode: 200,
        bodyBytes: Uint8List.fromList(fakeImage(r.url.toString())),
      ),
    );
    platform = memoryPlatform(http: http);
    registry = KartkaRegistry.build(platform, [downloadsFeature, _extras]);
  });

  test('supplies DownloadRepository and DownloadedLookup', () async {
    final repo = registry.maybe<DownloadRepository>()!;
    expect(registry.maybe<DownloadedLookup>(), same(repo));
    await repo.enqueue(mangaKey, ch1);
    final pages = await repo
        .watch(mangaKey, ch1.url)
        .firstWhere((s) => s.status == DownloadStatus.done)
        .then((_) => repo.offlinePages(mangaKey, ch1.url));
    final first = fixturePages().first;
    expect(
      await platform.pageImages(registry).load(pages!.first),
      fakeImage(first.imageUrl),
    );
    expect(await platform.kv.get(autoLastCheckKvKey), isNotNull);
  });

  test('works without a library part (auto check sees no manga)', () async {
    final bare = KartkaRegistry.build(platform, [downloadsFeature]);
    await platform.kv.set(autoDownloadKvKey, 'true');
    final repo = bare.maybe<DownloadRepository>()!;
    expect(await repo.offlinePages(mangaKey, ch1.url), isNull);
    await pumpEventQueue();
    expect(await platform.kv.get(autoLastCheckKvKey), isNotNull);
  });

  testWidgets('More tiles open the Downloads screen; auto switch persists', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: ListView(
              children: [for (final t in registry.settingsTiles) t(context)],
            ),
          ),
        ),
        ...registry.routes,
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(theme: buildDarkTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Auto-download new chapters'), findsOneWidget);
    expect(find.bySemanticsLabel('0 queued · 0 B used'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(await platform.kv.get(autoDownloadKvKey), 'true');

    await tester.tap(find.bySemanticsLabel('Downloads'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('No downloads'), findsOneWidget);
    expect(downloadsRoutePath, '/downloads');
  });
}

extension on KartkaPlatform {
  PageImageLoader pageImages(KartkaRegistry r) => PageImageLoader(
    http: http,
    blobs: blobs,
    imageHeaders: r.all<ImageHeaders>(),
  );
}
