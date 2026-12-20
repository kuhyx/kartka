import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/platform/size_cap.dart';

Uint8List _bytes(int n) => Uint8List(n);

void main() {
  test('the cap is 10 MB as the Files app counts it', () {
    expect(maxStoredFileBytes, 10000000);
  });

  group('capBytes', () {
    test('leaves bytes within the cap alone and never calls shrink', () async {
      final bytes = _bytes(10);
      var calls = 0;
      final out = await capBytes(bytes, (b, m) async {
        calls++;
        return null;
      }, maxBytes: 10);
      expect(identical(out, bytes), isTrue);
      expect(calls, 0);
    });

    test('takes the shrunk bytes when they fit', () async {
      final out = await capBytes(
        _bytes(11),
        (b, m) async => _bytes(m),
        maxBytes: 10,
      );
      expect(out.length, 10);
    });

    test(
      'keeps the original when shrink fails, throws or overshoots',
      () async {
        final bytes = _bytes(11);
        for (final shrink in <ImageShrinker>[
          (b, m) async => null,
          (b, m) async => throw StateError('not an image'),
          (b, m) async => _bytes(m + 1),
        ]) {
          final out = await capBytes(bytes, shrink, maxBytes: 10);
          expect(identical(out, bytes), isTrue);
        }
      },
    );
  });

  test('SizeCappedBlobStore shrinks only what is over the cap', () async {
    final inner = MemoryBlobStore();
    final seen = <int>[];
    final store = SizeCappedBlobStore(inner, (b, m) async {
      seen.add(b.length);
      return _bytes(3);
    }, maxBytes: 5);
    await store.put('p/0', _bytes(5));
    await store.put('p/1', _bytes(9));
    expect(seen, [9]);
    expect((await store.get('p/0'))!.length, 5);
    expect((await store.get('p/1'))!.length, 3);
    expect(await store.list('p/'), ['p/0', 'p/1']);
    await store.delete('p/0');
    expect(await inner.list(''), ['p/1']);
    expect(store.maxBytes, 5);
  });

  test('a file kept over the cap is told with its key and reason', () async {
    final kept = <String>[];
    final store = SizeCappedBlobStore(
      MemoryBlobStore(),
      (b, m) async => throw StateError('cannot_shrink'),
      maxBytes: 5,
      onKept: (key, bytes, reason) => kept.add('$key ${bytes.length} $reason'),
    );
    await store.put('p/0', _bytes(4));
    await store.put('p/1', _bytes(9));
    expect(kept, ['p/1 9 Bad state: cannot_shrink']);
  });

  test('capBytes names why it kept the original', () async {
    final reasons = <String>[];
    await capBytes(
      _bytes(11),
      (b, m) async => null,
      maxBytes: 10,
      onKept: reasons.add,
    );
    await capBytes(
      _bytes(11),
      (b, m) async => _bytes(12),
      maxBytes: 10,
      onKept: reasons.add,
    );
    expect(reasons, [
      'the shrinker gave nothing back',
      'the shrinker gave back 12 bytes, still over',
    ]);
  });
}
