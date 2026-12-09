import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/library/data/local_progress_repository.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/state/reader_session.dart';

import '../support/fakes.dart';

/// Opens leaving a chapter left its look-ahead images in the source's rate
/// limit, ahead of the next open's page 1 (1.4-1.6 s on opens in a row): only
/// the shown page's fetch goes as a shown call, the rest as look-ahead.
void main() {
  test('only the shown page is fetched ahead of the look-aheads', () async {
    final ahead = <String, bool>{};
    final source = FakeSource(
      chapterList: const [],
      pageMap: {'/c1': fakePages('/c1', 4)},
    );
    final s = ReaderSession(
      sourceId: 'fake',
      mangaUrl: '/m/1',
      chapterUrl: '/c1',
      deps: ReaderDeps(
        findSource: (id) async => source,
        progress: LocalProgressRepository(MemoryKeyValueStore()),
        prefs: ReaderPrefs(MemoryKeyValueStore()),
        loadImage: (p) async {
          ahead[p.imageUrl] = isAheadCall;
          return Uint8List(1);
        },
        now: () => DateTime.utc(2026, 12, 5),
      ),
    );
    await s.open();
    await pumpEventQueue();
    expect(ahead['https://img.test/c1/0.png'], isFalse);
    expect(ahead['https://img.test/c1/1.png'], isTrue);
    expect(ahead['https://img.test/c1/2.png'], isTrue);
    s.dispose();
  });
}
