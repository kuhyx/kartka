import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';

PageRef _p(int i) => PageRef(index: i, imageUrl: 'https://s.test/p$i.jpg');

/// Page 1 of the first chapter rows is warmed as background work, which the
/// host may hold for seconds or cancel for a shown page (0e89adae).
void main() {
  late List<String> asked;
  late Map<String, Completer<Uint8List>> pending;
  late PageImageWarmer warmer;

  setUp(() {
    asked = [];
    pending = {};
    warmer = PageImageWarmer((page) {
      asked.add(page.imageUrl);
      return (pending[page.imageUrl] = Completer<Uint8List>()).future;
    }, capacity: 4);
  });

  test('a background warm still out is sent again for the reader, a '
      "look-ahead's load included: the host cancels it (0e89adae)", () async {
    final warm = runAsBackground(() => warmer.warm([_p(0)]));
    await pumpEventQueue();
    final held = pending[_p(0).imageUrl]!;
    final ahead = runAsAhead(() => warmer.load(_p(0)));
    expect(asked, hasLength(2));
    held.completeError(const ExtensionCallCancelled());
    expect(await warm, isFalse, reason: 'cancelled: the caller asks again');
    pending[_p(0).imageUrl]!.complete(Uint8List(4));
    expect(await ahead, hasLength(4));
    expect(await warmer.load(_p(0)), hasLength(4));
    expect(asked, hasLength(2));
  });

  test("a background warm the host holds does not hold Continue's, not even "
      'for the same page', () async {
    unawaited(runAsBackground(() => warmer.warm([_p(0)])));
    await pumpEventQueue();
    unawaited(warmer.warm([_p(1), _p(0)]));
    await pumpEventQueue();
    expect(asked, [_p(0).imageUrl, _p(1).imageUrl]);
    pending[_p(1).imageUrl]!.complete(Uint8List(1));
    await pumpEventQueue();
    expect(asked.last, _p(0).imageUrl);
    pending[_p(0).imageUrl]!.complete(Uint8List(2));
    expect(await warmer.load(_p(0)), hasLength(2));
    expect(asked, hasLength(3), reason: 'then joined, not sent again');
  });

  test("the reader's own pages do not push out a warmed one", () async {
    final warm = warmer.warm([_p(0)]);
    await pumpEventQueue();
    pending[_p(0).imageUrl]!.complete(Uint8List(9));
    await warm;
    for (var i = 1; i < 20; i++) {
      warmer.load(_p(i)).ignore();
    }
    expect(await warmer.load(_p(0)), hasLength(9));
    expect(asked, hasLength(20));
  });
}
