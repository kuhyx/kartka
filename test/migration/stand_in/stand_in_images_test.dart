import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';
import 'package:kartka/migration/stand_in/stand_in_reader.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../fakes.dart';

const _key = 'dot|/m/one';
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

PageRef _pageOf(String id) =>
    PageRef(index: 0, imageUrl: extImageUrl(id, index: 0));

/// A site that lists a chapter's pages but refuses their images (bcf6a474).
void main() {
  late List<ScriptedSource> others;
  late DateTime clock;
  late StandInReader reader;
  final own = ScriptedSource('dot');

  setUp(() {
    others = [_has('a'), _has('b')];
    clock = DateTime.utc(2026, 12, 23);
    reader = StandInReader(
      targets: (_) async => others,
      entryOf: (key) async => LibraryEntry(
        key: key,
        sourceId: 'dot',
        mangaUrl: '/m/one',
        title: 'One Two Three',
        addedAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      stored: (_) async => (
        details: const MangaDetails(
          sourceId: 'dot',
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
    expect(await from(), 'dot');
    expect(reader.imageFailed(_key, _pageOf('dot'), _challenge), 'dot');
    expect(await from(), 'a');
    expect(await from(key: 'dot|/m/two'), 'dot');
    expect(reader.blocked('dot'), isFalse);
    expect(reader.imageFailed(_key, _pageOf('a'), _challenge), 'a');
    expect(await from(), 'b');
    expect(reader.whyNone(_key), isNull);
  });

  test('Retry, and a later open, ask the source again', () async {
    reader.imageFailed(_key, _pageOf('dot'), _challenge);
    expect(await from(fresh: true), 'dot');
    expect(await from(), 'a');
    clock = clock.add(StandInReader.rest);
    expect(await from(), 'dot');
  });

  test('with nothing else, its pages come again, and why', () async {
    reader
      ..imageFailed(_key, _pageOf('dot'), _challenge)
      ..imageFailed(_key, _pageOf('a'), _challenge);
    others = [_has('a')];
    expect(await from(), 'dot');
    expect(reader.whyNone(_key), contains('Cloudflare challenge'));
  });

  test('any other failure, and a plain image, change nothing', () async {
    const gone = ExtensionRuntimeException('HTTP error 404');
    expect(reader.imageFailed(_key, _pageOf('dot'), gone), isNull);
    const plain = PageRef(index: 0, imageUrl: 'https://img.test/1.png');
    expect(reader.imageFailed(_key, plain, _challenge), isNull);
    expect(await from(), 'dot');
  });
}
