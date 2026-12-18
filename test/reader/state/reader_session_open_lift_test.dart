import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/state/reader_session.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';

import '../../sources/suwayomi/fakes.dart';
import '../support/fakes.dart';
import 'session_fixture.dart';

/// 4737fcec: the Updates sheet (or the details screen's Continue) warms a
/// chapter's page list with no tier, so the Suwayomi client queues it
/// behind its 3 slots of other calls (a cold start's chapter refreshes,
/// 1-15 s each). Tapping that chapter joined the queued warm, and the open
/// waited on it: `ReaderProbe: <source> open waited on pages`. Now the
/// joining open lifts the warm's call out of the queue.
class _Http extends KartkaHttp {
  final refreshes = Completer<void>();

  @override
  Future<KartkaResponse> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    if (!body!.contains('KartkaPages')) await refreshes.future;
    return FakeKartkaHttp.text('{"data":{"x":1}}');
  }
}

/// A source whose page list goes through the real client.
class _Source extends FakeSource {
  new(this.client)
    : super(
        chapterList: sessionChapters,
        pageMap: {'/c/2': fakePages('/c/2', 5)},
      );

  final SuwayomiClient client;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await client.run('mutation KartkaPages { x }');
    return await super.pages(chapterUrl);
  }
}

void main() {
  test('an open joining a queued warm is not held behind the queue', () async {
    final http = _Http();
    final client = SuwayomiClient(http: http, settings: () => fixtureSettings);
    final src = _Source(client);
    final MangaSource source = src;
    final cache = PageListCache(MemoryKeyValueStore());
    final f = SessionFixture();
    // A cold start's chapter refreshes fill the client's 3 slots.
    for (var i = 0; i < 3; i++) {
      unawaited(client.run('mutation KartkaRefresh { x }'));
    }
    // The Updates sheet warms the chapter a tap most likely opens.
    cache.warm(source, '/c/2');
    await pumpEventQueue();
    final s = f.make(source: src, pageLists: cache);
    var opened = false;
    final open = s.open().then((_) => opened = true);
    await pumpEventQueue();
    // The refreshes take 3 s; then everything finishes.
    f.clock = f.clock.add(const Duration(seconds: 3));
    http.refreshes.complete();
    await open;
    await pumpEventQueue();
    expect(s.phase, ReaderPhase.ready);
    final probes = [
      for (final e in await f.diagnostics.entries())
        if (e.kind == 'reader.open') e.error,
    ];
    expect(probes, isEmpty, reason: 'the open waited on the queue');
    expect(opened, isTrue);
    expect(
      src.pageCalls.where((c) => c == '/c/2'),
      hasLength(1),
      reason: 'the warm was joined, not redone',
    );
  });
}
