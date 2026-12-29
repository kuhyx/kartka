import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/until_foreground.dart';

void main() {
  testWidgets('waits while the app is off screen only', (tester) async {
    final states = tester.binding.handleAppLifecycleStateChanged;
    var back = 0;
    states(AppLifecycleState.resumed);
    expect(await untilForeground(), isFalse);
    expect(back, 0);
    states(AppLifecycleState.inactive);
    states(AppLifecycleState.hidden);
    final wait = untilForeground().then((waited) {
      expect(waited, isTrue);
      back++;
    });
    states(AppLifecycleState.paused);
    await tester.pump();
    expect(back, 0);
    states(AppLifecycleState.hidden);
    states(AppLifecycleState.inactive);
    states(AppLifecycleState.resumed);
    await wait;
    expect(back, 1);
  });

  testWidgets('waits for the first screen of an app started without one', (
    tester,
  ) async {
    tester.binding
      ..resetInternalState()
      ..handleAppLifecycleStateChanged(AppLifecycleState.detached);
    var opened = false;
    final wait = untilFirstScreen().then((_) => opened = true);
    await tester.pump();
    expect(opened, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait;
    await untilFirstScreen();
  });
}
