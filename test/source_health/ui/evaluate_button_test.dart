import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/source_health/eval/source_evaluator.dart';
import 'package:kartka/source_health/ui/evaluate_button.dart';
import 'package:kartka/source_health/ui/sources_tab.dart';
import 'package:material_ui/material_ui.dart';

import '../fixtures.dart';
import 'harness.dart';

class _Evaluator extends Fake implements SourceEvaluator {
  @override
  final progress = ValueNotifier<EvalProgress?>(null);

  final result = Completer<bool>();
  final forced = <bool>[];

  @override
  Future<bool> run({bool force = false}) {
    forced.add(force);
    return result.future;
  }
}

void main() {
  const button = Key('evaluate-now');
  const running = Key('evaluating');

  testWidgets('the Sources tab checks all sources on a tap and counts them', (
    tester,
  ) async {
    final evaluator = _Evaluator();
    final feed = ControlledFeed();
    await tester.pumpWidget(host(SourcesTab(feed: feed, evaluator: evaluator)));
    feed.controller.add(fixtureRecords());
    await tester.pump();
    expect(find.byKey(const Key('evaluated-at')), findsOne);
    await tester.tap(find.byKey(button));
    expect(evaluator.forced, [true]);

    AppProgress ring() => tester.widget(
      find.descendant(
        of: find.byKey(running),
        matching: find.byType(AppProgress),
      ),
    );
    evaluator.progress.value = (done: 0, total: 0);
    await tester.pump();
    expect(find.byKey(button), findsNothing);
    expect(ring().value, isNull);
    evaluator.progress.value = (done: 12, total: 160);
    await tester.pump();
    expect(find.text('12/160'), findsOne);
    expect(ring().value, .075);

    evaluator.progress.value = null;
    evaluator.result.complete(true);
    await tester.pumpAndSettle();
    expect(find.byKey(button), findsOne);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a check that did not publish says so', (tester) async {
    final evaluator = _Evaluator()..result.complete(false);
    await tester.pumpWidget(host(EvaluateButton(evaluator)));
    await tester.tap(find.byKey(button));
    await tester.pump();
    await tester.pump();
    expect(find.text('Not checked'), findsOne);
  });

  testWidgets('without a check there is no button', (tester) async {
    final feed = ControlledFeed();
    await tester.pumpWidget(host(SourcesTab(feed: feed)));
    feed.controller.add(fixtureRecords());
    await tester.pump();
    expect(find.byKey(button), findsNothing);
  });
}
