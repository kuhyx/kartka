import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/state/english_pages.dart';

void main() {
  test('a page under way is not asked for twice', () async {
    final pages = EnglishPages();
    addTearDown(pages.dispose);
    final answer = Completer<Uint8List>();
    var asked = 0;
    Future<Uint8List> translate() {
      asked++;
      return answer.future;
    }

    final first = pages.show('/c/1', 0, translate);
    await pages.show('/c/1', 0, translate);
    expect((asked, pages.busy), (1, true));
    answer.complete(Uint8List(2));
    await first;
    expect(pages.busy, isFalse);
    expect(await pages.of('/c/1', 0), hasLength(2));
    expect(pages.of('/c/2', 0), isNull);
  });

  test('a page that failed can be asked for again', () async {
    final pages = EnglishPages();
    addTearDown(pages.dispose);
    final failed = pages.show('/c/1', 0, () async => throw StateError('no'));
    await expectLater(failed, throwsStateError);
    expect((pages.busy, pages.of('/c/1', 0)), (false, null));
    await pages.show('/c/1', 0, () async => Uint8List(1));
    expect(pages.of('/c/1', 0), isNotNull);
  });
}
