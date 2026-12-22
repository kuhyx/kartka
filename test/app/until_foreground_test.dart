import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/until_foreground.dart';

void main() {
  testWidgets('waits while the app is off screen only', (tester) async {
    final states = tester.binding.handleAppLifecycleStateChanged;
    var back = 0;
    states(AppLifecycleState.resumed);
    await untilForeground().then((_) => back++);
    expect(back, 1);
    states(AppLifecycleState.inactive);
    states(AppLifecycleState.hidden);
    final wait = untilForeground().then((_) => back++);
    states(AppLifecycleState.paused);
    await tester.pump();
    expect(back, 1);
    states(AppLifecycleState.hidden);
    states(AppLifecycleState.inactive);
    states(AppLifecycleState.resumed);
    await wait;
    expect(back, 2);
  });
}
