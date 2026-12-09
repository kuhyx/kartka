import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/reader/logic/shown_page_wait.dart';

import 'session_fixture.dart';

/// reader.open `open to page 1 waited on image` (8b66d994): the source's
/// rate limiter is shared by its covers and its pages, so a page 1 asked
/// for beside a grid's queued covers waited behind them. An open holds the
/// covers that have not started back until its first pages are in.
void main() {
  final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...utf8.encode('x')]);

  /// Opens a chapter with 6 covers queued (2 start at once, 4 wait, 2 more
  /// may start as those finish) and
  /// returns the covers started while page 1 and 2 are still loading, and
  /// after they land.
  Future<(int, int)> run({required bool yieldCovers}) async {
    final f = SessionFixture();
    final started = <String>[];
    final coverGates = <String, Completer<Uint8List>>{};
    final cache = CoverCache(
      load: (url) {
        started.add(url);
        return (coverGates[url] = Completer<Uint8List>()).future;
      },
      releaseGrace: Duration.zero,
    );
    for (var i = 0; i < 6; i++) {
      unawaited(cache.get('https://a.test/$i.jpg'));
    }
    await pumpEventQueue();
    expect(started, hasLength(2));
    final page0 = f.imageGates['https://img.test/c/2/0.png'] = Completer();
    final s = f.make(
      shownPages: ShownPageWait(onHold: yieldCovers ? cache.yieldTo : null),
    );
    await s.open();
    // The two covers on the wire finish: the next ones would start.
    for (final c in coverGates.values.toList()) {
      c.complete(png);
    }
    await pumpEventQueue();
    final during = started.length;
    page0.complete();
    await pumpEventQueue();
    s.dispose();
    await pumpEventQueue();
    return (during, started.length);
  }

  test('without the hold, queued covers start ahead of page 1', () async {
    final (during, _) = await run(yieldCovers: false);
    expect(during, greaterThan(2));
  });

  test('an open holds queued covers back until its pages are in', () async {
    final (during, after) = await run(yieldCovers: true);
    expect(during, 2, reason: 'no cover starts while page 1 loads');
    expect(after, 4, reason: 'the held covers start once the pages land');
  });
}
