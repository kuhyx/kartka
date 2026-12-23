import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';
import 'package:kartka/migration/stand_in/stand_in_reader.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

const _key = 'suwayomi:1|/m/one';
const _challenge = ExtensionRuntimeException(
  'Cloudflare challenge: open the source in WebView once',
);

ScriptedSource _has(String id) => ScriptedSource(id)
  ..offerFull(
    'One Two Three',
    'One Two Three',
    '$id/m',
    authors: ['Ann Author'],
    chapterCount: 3,
  );

/// As DeviceExtSource makes them: with the extension's own id.
PageRef _pageOf(String id) =>
    PageRef(index: 0, imageUrl: extImageUrl(id.split(':').last, index: 0));

/// A site that lists a chapter's pages but refuses their images (bcf6a474).
void main() {
  late List<ScriptedSource> others;
  late DateTime clock;
  late StandInReader reader;
  final own = ScriptedSource('suwayomi:1');

  setUp(() {
    others = [_has('suwayomi:2'), _has('suwayomi:3')];
    clock = DateTime.utc(2026, 12, 23);
    reader = StandInReader(
      targets: (_) async => others,
      entryOf: (key) async => LibraryEntry(
        key: key,
        sourceId: 'suwayomi:1',
        mangaUrl: '/m/one',
        title: 'One Two Three',
        addedAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      stored: (_) async => (
        details: const MangaDetails(
          sourceId: 'suwayomi:1',
          url: '/m/one',
          title: 'One Two Three',
          authors: ['Ann Author'],
        ),
        chapters: chaptersOf('/own', [3, 2, 1]),
        readUrls: const <String>{},
      ),
      known: (_) async => null,
      numberOf: (_, _) async => null,
      kv: MemoryKeyValueStore(),
      finder: StandInFinder(hedge: const Duration(milliseconds: 20)),
      limit: const Duration(milliseconds: 400),
      now: () => clock,
    );
  });

  /// The source the pages came from.
  Future<String> from({String key = _key, bool fresh = false}) async {
    final pages = await reader.pages(
      key,
      own,
      '/own/2',
      (source, url) async => [_pageOf(source.ref.id)],
      fresh: fresh,
    );
    return extImageSource(pages.single.imageUrl)!;
  }

  test('one after another is left, for this manga only', () async {
    expect(await from(), 'suwayomi:1');
    expect(
      reader.imageFailed(_key, _pageOf('suwayomi:1'), _challenge),
      'suwayomi:1',
    );
    expect(await from(), 'suwayomi:2');
    expect(await from(key: 'suwayomi:1|/m/two'), 'suwayomi:1');
    expect(reader.blocked('suwayomi:1'), isFalse);
    expect(
      reader.imageFailed(_key, _pageOf('suwayomi:2'), _challenge),
      'suwayomi:2',
    );
    expect(await from(), 'suwayomi:3');
    expect(reader.whyNone(_key), isNull);
  });

  test('Retry, and a later open, ask the source again', () async {
    reader.imageFailed(_key, _pageOf('suwayomi:1'), _challenge);
    expect(await from(fresh: true), 'suwayomi:1');
    expect(await from(), 'suwayomi:2');
    clock = clock.add(StandInReader.rest);
    expect(await from(), 'suwayomi:1');
  });

  test('with nothing else, its pages come again, and why', () async {
    reader
      ..imageFailed(_key, _pageOf('suwayomi:1'), _challenge)
      ..imageFailed(_key, _pageOf('suwayomi:2'), _challenge);
    others = [_has('suwayomi:2')];
    expect(await from(), 'suwayomi:1');
    expect(reader.whyNone(_key), contains('Cloudflare challenge'));
  });

  test('any other failure, and a plain image, change nothing', () async {
    const gone = ExtensionRuntimeException('HTTP error 404');
    expect(reader.imageFailed(_key, _pageOf('suwayomi:1'), gone), isNull);
    const plain = PageRef(index: 0, imageUrl: 'https://img.test/1.png');
    expect(reader.imageFailed(_key, plain, _challenge), isNull);
    expect(await from(), 'suwayomi:1');
  });
}
