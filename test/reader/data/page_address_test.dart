import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/downloads/engine/download_engine.dart';
import 'package:kartka/downloads/queue/download_task.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/page_source.dart';
import 'package:kartka/reader/data/page_warm_slot.dart';
import 'package:kartka/sources/device_ext/device_ext_api.dart';
import 'package:kartka/sources/device_ext/device_ext_source.dart';

import '../support/fakes.dart';

/// As AllManga: every manga's second chapter is `2`, and its page list
/// fails unless the host is told which manga it is of (bcf6a474).
Object? _answer(String method, Map<String, Object?> args) => switch (args) {
  {'url': '2', 'manga': final String manga} when method == 'pages' => [
    {'index': 0, 'url': '', 'imageUrl': 'https://i$manga/2.jpg'},
  ],
  _ => throw const ExtensionRuntimeException('getClass() on a null object'),
};

void main() {
  late FakeExtensionRuntime runtime;
  late DeviceExtSource source;
  late PageListCache cache;
  final keys = [
    for (final m in ['/m/1', '/m/2']) mangaKeyOf('suwayomi:47', m),
  ];

  setUp(() {
    runtime = FakeExtensionRuntime(handler: _answer);
    source = DeviceExtSource(
      info: const DeviceSourceInfo(
        id: '47',
        name: 'AllManga',
        lang: 'en',
        supportsLatest: true,
      ),
      runtime: runtime,
    );
    cache = PageListCache(MemoryKeyValueStore());
  });

  /// The image the extension named, as the page's url carries it.
  Matcher of(String manga) => contains(Uri.encodeComponent('https://i$manga'));

  test('only a source that needs it gets an address', () {
    expect(pageAddress(FakeSource(), '/m/1', '/c/2'), '/c/2');
    expect(pageAddress(source, '/m/1', '2'), isNot('2'));
  });

  test('a bare url still works for the extensions it is enough for', () async {
    await expectLater(
      source.pages('2'),
      throwsA(isA<ExtensionRuntimeException>()),
    );
    expect(runtime.calls.single.$2, {'id': '47', 'url': '2'});
  });

  test('two manga with the same chapter url each open their own', () async {
    for (final (key, manga) in [(keys[0], '/m/1'), (keys[1], '/m/2')]) {
      final got = await loadChapterPages(
        key: key,
        chapterUrl: '2',
        downloads: null,
        source: source,
        cache: cache,
      );
      expect(got.pages.single.imageUrl, of(manga));
    }
  });

  test('a chapter warmed ahead is the one its reader opens', () async {
    PageWarmSlot(
      cache: cache,
      findSource: (_) async => source,
      progress: () => FakeProgress(
        initial: ReadingProgress(
          key: keys[1],
          chapterUrl: '2',
          chapterNumber: 2,
          page: 0,
          readAt: DateTime.utc(2026, 12, 23),
        ),
      ),
      downloads: () => null,
      images: PageImageWarmer((_) async => Uint8List(1), count: 1),
    ).loaded(keys[1]);
    await pumpEventQueue();
    expect(runtime.calls, hasLength(1));
    final got = await loadChapterPages(
      key: keys[1],
      chapterUrl: '2',
      downloads: null,
      source: source,
      cache: cache,
    );
    expect(got.pages.single.imageUrl, of('/m/2'));
    expect(runtime.calls, hasLength(1));
  });

  test('a download asks for the chapter of its manga', () async {
    final loaded = <String>[];
    await DownloadEngine(
      blobs: MemoryBlobStore(),
      loadPage: (page) async {
        loaded.add(page.imageUrl);
        return Uint8List(1);
      },
      sourceFor: (_) async => source,
    ).download(
      DownloadTask(
        mangaKey: keys[0],
        chapter: const ChapterInfo(url: '2', name: 'Ch. 2'),
        enqueuedAt: DateTime.utc(2026),
      ),
      onProgress: (_) {},
    );
    expect(loaded.single, of('/m/1'));
  });
}
