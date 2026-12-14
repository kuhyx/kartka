import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/extension_runtime.dart';

import 'session_fixture.dart';

/// A page the host cancelled (the reader was left, or the shown page took
/// its turn) is not a failure: no `reader.page` entry (89b4f392, as for
/// `reader.advance`, 39c6e810).
void main() {
  late SessionFixture f;
  setUp(() => f = SessionFixture());

  Future<int> pageEntries() async => [
    for (final e in await f.diagnostics.entries())
      if (e.kind == 'reader.page') e,
  ].length;

  test('a cancelled page load reports nothing and still throws', () async {
    final s = f.make();
    await s.open();
    f.imageError = const ExtensionCallCancelled();
    await expectLater(s.image(0), throwsA(isA<ExtensionCallCancelled>()));
    await pumpEventQueue();
    expect(await pageEntries(), 0);
  });

  test('a failed page load is still reported', () async {
    final s = f.make();
    await s.open();
    f.imageError = StateError('HTTP 500');
    await expectLater(s.image(0), throwsStateError);
    await pumpEventQueue();
    expect(await pageEntries(), 1);
  });
}
