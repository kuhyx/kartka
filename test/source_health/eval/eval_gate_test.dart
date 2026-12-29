import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';

import 'eval_fakes.dart';

void _lifecycle(List<AppLifecycleState> states) => states.forEach(
  TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged,
);

void _hide() => _lifecycle([
  AppLifecycleState.resumed,
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
]);

void _show() =>
    _lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an open chapter holds the check until it is left', () async {
    final gate = openGate()
      ..screenChanged('/')
      ..screenChanged(readRoutePattern)
      ..screenChanged(readRoutePattern);
    expect(gate.pauses, 1);
    var ready = false;
    final wait = gate.ready().then((_) => ready = true);
    await pumpEventQueue();
    expect(ready, isFalse);
    gate.screenChanged('/');
    await wait;
    expect(ready, isTrue);
  });

  test('a hidden app holds the check and says so', () async {
    final gate = openGate();
    var hidden = 0;
    await gate.watch(() async {
      _hide();
      expect(gate.pauses, 1);
      expect(hidden, 1);
      var ready = false;
      final wait = gate.ready().then((_) => ready = true);
      await pumpEventQueue();
      expect(ready, isFalse);
      _show();
      await wait;
    }, onLeave: () => hidden++);
    _hide();
    _show();
    expect(gate.pauses, 1);
    expect(hidden, 1);
  });

  test('in the job it goes on off the screen until the time is over', () async {
    final gate = openGate()..screenChanged(readRoutePattern);
    var left = 0;
    await gate.watch(() async {
      gate.startJob();
      _hide();
      // The chapter that is open behind the dark screen does not count.
      await gate.ready();
      expect((gate.pauses, left), (1, 0));
      gate
        ..endJob()
        ..endJob();
      expect((gate.pauses, left), (2, 1));
      var ready = false;
      final wait = gate.ready().then((_) => ready = true);
      await pumpEventQueue();
      expect(ready, isFalse);
      gate.startJob();
      await wait;
      // Back on the screen, the end of the job changes nothing.
      _show();
      gate.endJob();
      expect((gate.pauses, left), (2, 1));
    }, onLeave: () => left++);
  });

  test('an app without a screen stops with the job', () async {
    final binding = TestWidgetsFlutterBinding.instance
      ..resetInternalState()
      ..handleAppLifecycleStateChanged(AppLifecycleState.detached);
    expect(binding.lifecycleState, AppLifecycleState.detached);
    final gate = openGate();
    await gate.watch(() async {
      gate.startJob();
      await gate.ready();
      gate.endJob();
      expect(gate.pauses, 1);
      var ready = false;
      final wait = gate.ready().then((_) => ready = true);
      await pumpEventQueue();
      expect(ready, isFalse);
      // The user opens it.
      _lifecycle([AppLifecycleState.resumed]);
      await wait;
    });
  });

  test('taps hold the check', () {
    fakeAsync((async) {
      final quiet = UserQuiet(now: () => async.getClock(DateTime(2026)).now());
      final gate = EvalGate(online: () async => true, quiet: () => quiet);
      async.elapse(const Duration(minutes: 5));
      quiet.touched();
      var ready = false;
      gate.ready().then((_) => ready = true).ignore();
      async.elapse(const Duration(seconds: 4));
      expect(ready, isFalse);
      async.elapse(const Duration(seconds: 2));
      expect(ready, isTrue);
    });
  });

  test('a lost network is waited for', () {
    fakeAsync((async) {
      final answers = [false, false, true];
      final gate = EvalGate(online: () async => answers.removeAt(0));
      bool? lost;
      gate.lostNetwork().then((v) => lost = v).ignore();
      async.elapse(const Duration(seconds: 59));
      expect(lost, isNull);
      async.elapse(const Duration(seconds: 2));
      expect(lost, isTrue);
    });
  });

  test('with a network nothing was lost', () async {
    expect(await openGate().lostNetwork(), isFalse);
  });
}
