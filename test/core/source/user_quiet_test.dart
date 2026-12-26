import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/source/user_quiet.dart';

void main() {
  void timed(void Function(FakeAsync async, UserQuiet quiet) body) => fakeAsync(
    (async) =>
        body(async, UserQuiet(now: async.getClock(DateTime.utc(2026)).now)),
  );

  test('starting the app and each touch hold a call back 10 s', () {
    timed((async, quiet) {
      var ran = false;
      unawaited(quiet.run(() async => ran = true));
      async.elapse(const Duration(seconds: 9));
      expect(ran, isFalse, reason: 'the app started 9 s ago');
      quiet.touched();
      async.elapse(const Duration(seconds: 9));
      expect(ran, isFalse, reason: 'a touch 9 s ago');
      async.elapse(const Duration(seconds: 1));
      expect(ran, isTrue);
    });
  });

  test('a user who never stops touching holds a call at most a minute', () {
    timed((async, quiet) {
      var ran = false;
      unawaited(quiet.run(() async => ran = true));
      for (var s = 0; s < 59; s++) {
        async.elapse(const Duration(seconds: 1));
        quiet.touched();
      }
      expect(ran, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(ran, isTrue);
    });
  });

  test('calls go one at a time, and a failed one frees the next', () {
    timed((async, quiet) {
      final first = Completer<int>();
      Object? error;
      quiet
          .run(() => first.future)
          .then<void>(
            (_) {},
            onError: (Object e) {
              error = e;
            },
          )
          .ignore();
      int? second;
      quiet.run(() async => 2).then((v) => second = v).ignore();
      async.elapse(const Duration(seconds: 30));
      expect(second, isNull, reason: 'the first is still out');
      first.completeError(StateError('no'));
      async.flushMicrotasks();
      expect(error, isA<StateError>());
      expect(second, 2);
    });
  });
}
