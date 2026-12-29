import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/source_health/eval/eval_starter.dart';

void main() {
  test('it starts on the first screen and looks again after a rest', () {
    var at = DateTime(2026, 12, 29, 8);
    var runs = 0;
    final starter = EvalStarter(() async => runs++, now: () => at)
      ..screenChanged('/library');
    expect(runs, 1);
    at = at.add(const Duration(hours: 5));
    starter.screenChanged('/sources');
    expect(runs, 1);
    at = at.add(const Duration(hours: 1));
    starter.screenChanged('/library');
    expect(runs, 2);
  });
}
