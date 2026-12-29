import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/sync/rtdb_transport.dart';
import 'package:kartka/sync/rtdb_writer.dart';

void main() {
  test('writes and deletes in one update', () async {
    final db = InMemoryRtdb({
      'a': {'old': 1},
    });
    await TransportRtdbWriter(() async => db)
        .patch({'a/old': null, 'a/new': 2});
    expect(db.tree, {
      'a': {'new': 2},
    });
    expect(db.writes, 1);
  });

  test('signed out it throws', () async {
    await expectLater(
      TransportRtdbWriter(() async => null).patch(const {'a': 1}),
      throwsStateError,
    );
  });
}
