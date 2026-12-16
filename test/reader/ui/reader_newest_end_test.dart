import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show WaitWatch;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/data/reader_settings.dart';
import 'package:kartka/reader/logic/reader_mode.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/ui/reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import '../state/ahead_fixture.dart' show StoredLists;
import '../support/fakes.dart';
import 'reader_harness.dart';

/// perf.slow `reader.chapter` 19643be5 on build 752 (longest 19 s): the
/// end of the newest chapter. Its stored list ends there, and the fresh
/// list on Suwayomi makes the server ask the site (4-15 s on MangaFire).
/// The trailing slot spun on that list; now it shows the end, noting the
/// check, and only a named next chapter's pages are a timed wait.
void main() {
  const listTakes = Duration(seconds: 15);

  testWidgets('the end of the newest chapter is no 15 s spinner', (
    tester,
  ) async {
    final prefs = ReaderPrefs(MemoryKeyValueStore());
    await prefs.setModeFor('fake|/m/1', ReaderMode.pagedLtr);
    await prefs.saveSettings(const ReaderSettings());
    final source = _SlowListSource(listTakes);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderScreen(
          sourceId: source.id,
          mangaUrl: '/m/1',
          chapterUrl: '/c/3',
          system: FakeReaderSystem(),
          onOpenChapter: (_, {atEnd = false}) {},
          onExit: () {},
          deps: ReaderDeps(
            findSource: (_) async => source,
            prefs: prefs,
            loadImage: (_) async => onePixelPng,
            precache: (_, _) async {},
            storedChapters: const StoredLists(harnessChapters),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 2000));
    // Pages 2-3, then the trailing slot (10 ms frames: the page animates).
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      for (var t = 0; t < 30; t++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }
    expect(find.text('Checking for newer chapters'), findsOneWidget);
    var spunMs = 0;
    for (var t = 0; t < listTakes.inMilliseconds + 1000; t += 100) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.byType(WaitWatch).evaluate().isNotEmpty) spunMs += 100;
    }
    // ignore: avoid_print -- the measured wait is the test's record
    print('trailing spinner: $spunMs ms');
    expect(spunMs, lessThan(1000), reason: 'the trailing slot spun');
    expect(spokenIcon('No more chapters'), findsOneWidget);
    expect(find.text('Checking for newer chapters'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}

/// The newest chapter, 3 pages; its fresh list takes [listTakes].
class _SlowListSource extends FakeSource {
  new(this.listTakes)
    : super(
        chapterList: harnessChapters,
        pageMap: {'/c/3': fakePages('/c/3', 3)},
      );

  final Duration listTakes;

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    await Future<void>.delayed(listTakes);
    return await super.chapters(mangaUrl);
  }
}
