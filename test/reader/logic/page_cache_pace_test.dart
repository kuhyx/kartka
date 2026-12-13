import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/logic/page_cache.dart';

/// The reader.page wait (28fffd0a) under `slow-images:800` at a 500 ms
/// reading pace (`f7_page_turns.sh 1000 8 500`): the host holds each image
/// [hostMs]; the reader turns every [paceMs] after the page showed. Returns
/// the longest spinner of [turns] turns, in ms.
int worstTurn({
  int lookAheadParallel = 3,
  Duration slowShown = const Duration(milliseconds: 400),
  int window = 6,
  int hostMs = 1600,
  int paceMs = 500,
  int turns = 10,
}) {
  var worst = 0;
  fakeAsync((async) {
    final cache = PageCache(
      lookAheadParallel: lookAheadParallel,
      slowShown: slowShown,
      fetch: (i) => Future<Uint8List>.delayed(
        Duration(milliseconds: hostMs),
        () => Uint8List.fromList([i]),
      ),
    );
    Duration? shownAt;
    void show(int page) {
      shownAt = async.elapsed;
      cache.focus(page, [for (var k = 1; k <= window; k++) page + k]);
      unawaited(
        cache.get(page).then((_) {
          final waited = (async.elapsed - shownAt!).inMilliseconds;
          if (page > 0 && waited > worst) worst = waited;
          // Read the page for [paceMs] once it showed, then turn.
          Timer(Duration(milliseconds: paceMs), () {
            if (page < turns) show(page + 1);
          });
        }),
      );
    }

    show(0);
    async.elapse(const Duration(seconds: 60));
  });
  return worst;
}

void main() {
  test('one look-ahead after the shown page (before): a reader spins', () {
    final w = worstTurn(
      lookAheadParallel: 1,
      slowShown: const Duration(days: 1),
    );
    expect(w, greaterThan(1000));
  });

  test('the look-aheads at once keep a 500 ms reader under 1 s', () {
    expect(worstTurn(), lessThan(1000));
  });
}
