import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show WaitWatch;
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/ui/reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'reader_harness.dart';

/// reader.open on a source whose page list takes 20 s and then comes
/// (AllManga on 2026-12-20: allmanga.to sent nothing, the extension's
/// WebView waited its 20 s, 971debc8). The open itself is the host's; the
/// test times what the open reports: a spinner's life under a [WaitWatch]
/// over 1 s is a perf.slow report.
void main() {
  const host = Duration(seconds: 20);

  testWidgets('the second open of a 20 s source reports no wait', (
    tester,
  ) async {
    final kv = MemoryKeyValueStore();
    final waits = <String, List<int>>{};
    var now = 0;

    Future<int> open(String label) async {
      final source = _SlowListSource(host);
      final start = now;
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderScreen(
            sourceId: source.id,
            mangaUrl: '/m/1',
            chapterUrl: '/c/2',
            system: FakeReaderSystem(),
            onOpenChapter: (_, {atEnd = false}) {},
            onExit: () {},
            deps: ReaderDeps(
              findSource: (_) async => source,
              prefs: ReaderPrefs(MemoryKeyValueStore()),
              pageLists: PageListCache(
                kv,
                now: () =>
                    DateTime.utc(2026, 12, 20).add(Duration(milliseconds: now)),
              ),
              loadImage: (p) async => onePixelPng,
              precache: (_, _) async {},
            ),
          ),
        ),
      );
      Object? watching;
      int? since;
      int shownMs = 0;
      var readyAt = -1;
      for (var t = 0; t < 25000; t += 100) {
        await tester.pump(const Duration(milliseconds: 100));
        now += 100;
        final live = find.byType(WaitWatch).evaluate();
        if (live.isNotEmpty) {
          watching ??= (live.first as StatefulElement).state;
          since ??= now;
        } else if (since != null) {
          shownMs = now - since;
          since = null;
        }
        if (readyAt < 0 && find.byType(PageView).evaluate().isNotEmpty) {
          readyAt = now - start;
        }
      }
      // ignore: avoid_print -- the measured waits are the test's record
      print(
        '$label: page 1 shown after $readyAt ms, '
        'reported reader.open wait $shownMs ms',
      );
      waits[label] = [readyAt, shownMs];
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
      return shownMs;
    }

    final first = await open('first open');
    final second = await open('second open');
    expect(first, greaterThan(1000), reason: 'the first open is reported');
    expect(second, lessThan(1000), reason: 'a known 20 s source is not');
  });
}

class _SlowListSource extends FakeSource {
  _SlowListSource(this.host)
    : super(
        chapterList: harnessChapters,
        pageMap: {'/c/2': fakePages('/c/2', 4)},
      );

  final Duration host;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await Future<void>.delayed(host);
    return super.pages(chapterUrl);
  }
}
