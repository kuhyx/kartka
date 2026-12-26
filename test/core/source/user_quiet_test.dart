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

  test('idle waits 5 s after a touch, 15 s at most, and not for the tap that '
      'started the work', () {
    timed((async, quiet) {
      async.elapse(const Duration(seconds: 60));
      quiet.touched();
      final since = quiet.now();
      var own = false;
      var other = false;
      quiet.idle(since: since).then((_) => own = true).ignore();
      quiet.idle().then((_) => other = true).ignore();
      async.flushMicrotasks();
      expect((own, other), (true, false));
      async.elapse(const Duration(seconds: 5));
      expect(other, isTrue);
      var capped = false;
      quiet
        ..touched()
        ..idle(since: since).then((_) => capped = true).ignore();
      for (var s = 0; s < 14; s++) {
        async.elapse(const Duration(seconds: 1));
        quiet.touched();
      }
      expect(capped, isFalse, reason: 'touched after the start');
      async.elapse(const Duration(seconds: 1));
      expect(capped, isTrue);
    });
  });

  test('turns on one source start 1.1 s apart, on two at once', () {
    timed((async, quiet) {
      async.elapse(const Duration(seconds: 60));
      final start = quiet.now();
      final at = <String, int>{};
      for (final (name, source) in [('a1', 'a'), ('a2', 'a'), ('b1', 'b')]) {
        quiet
            .turn(source)
            .then(
              (_) => at[name] = quiet.now().difference(start).inMilliseconds,
            )
            .ignore();
      }
      async.elapse(const Duration(seconds: 3));
      expect(at, {'a1': 0, 'b1': 0, 'a2': 1100});
    });
  });
}
