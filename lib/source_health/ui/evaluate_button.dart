import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:kartka/source_health/eval/source_evaluator.dart';
import 'package:material_ui/material_ui.dart';

/// Checks every source now; a ring and "12/160" while a check runs.
class EvaluateButton extends StatelessWidget {
  /// Starts [evaluator] and shows how far it is.
  const new(this.evaluator, {super.key});

  /// The weekly check of this device.
  final SourceEvaluator evaluator;

  Future<void> _run(BuildContext context) async {
    final published = await evaluator.run(force: true);
    if (published || !context.mounted) return;
    showError(context, 'Not checked');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<EvalProgress?>(
    valueListenable: evaluator.progress,
    builder: (context, p, _) => p == null
        ? IconButton(
            key: const Key('evaluate-now'),
            icon: const Icon(Icons.refresh),
            tooltip: 'Check all sources',
            onPressed: () => unawaited(_run(context)),
          )
        : Row(
            key: const Key('evaluating'),
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              SizedBox.square(
                dimension: AppSpacing.lg,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: p.total == 0 ? null : p.done / p.total,
                ),
              ),
              if (p.total > 0)
                Text(
                  '${p.done}/${p.total}',
                  semanticsLabel: '${p.done} of ${p.total} sources checked',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
  );
}
