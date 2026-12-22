import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/library/cover_backfill.dart';

void main() {
  test('nothing missing: nothing is waited for', () async {
    await CoverBackfill(
      missing: () async => const [],
      fetch: (_) => fail('no fetch'),
      wait: (_) => fail('no wait'),
    ).start();
  });

  test('one at a time, on screen only; a failure stops nothing', () async {
    final log = <String>[];
    var running = 0;
    final fill = CoverBackfill(
      missing: () async => ['a', 'b', 'c'],
      fetch: (url) async {
        expect(++running, 1);
        await null;
        running--;
        log.add(url);
        if (url == 'a') throw Exception('Unable to resolve host "a"');
        if (url == 'b') throw StateError('no cover');
        return null;
      },
      foreground: () async => log.add('shown'),
      wait: (d) async => log.add('${d.inSeconds}s'),
    );
    // A second start while it runs does nothing.
    await Future.wait([fill.start(), fill.start()]);
    expect(log, ['10s', 'shown', 'a', '30s', 'shown', 'b', 'shown', 'c']);
  });
}
