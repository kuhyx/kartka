import 'package:design_system/design_system.dart';
import 'package:kartka/core/redact.dart';
import 'package:material_ui/material_ui.dart';

/// Shown instead of the ranking when it could not be read.
class HealthReadError extends StatelessWidget {
  /// Shows [error], without the token in its address.
  const new(this.error, {super.key});

  /// What the read failed with.
  final Object error;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.sm,
        children: [
          Icon(
            Icons.error_outline,
            size: 48,
            color: Theme.of(context).colorScheme.error,
            semanticLabel: "Couldn't read source health",
          ),
          Text(redactUrlQueries('$error'), textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}
