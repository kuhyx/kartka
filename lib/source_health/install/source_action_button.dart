import 'package:design_system/design_system.dart';
import 'package:kartka/core/ui/snack_mark.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:kartka/source_health/install/source_installs.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/ui/health_badge.dart';
import 'package:kartka/source_health/ui/health_icons.dart';
import 'package:material_ui/material_ui.dart';

/// Install / Installing… / Open for one source, on its card and detail page.
/// A failed install shows a snackbar with the redacted reason.
class SourceActionButton extends StatelessWidget {
  /// Creates the button for [record].
  const new({required this.record, required this.installs, super.key});

  /// The source.
  final SourceHealthRecord record;

  /// Shared install state.
  final SourceInstalls installs;

  Future<void> _install(BuildContext context) async {
    final error = await installs.install(record);
    if (error == null || !context.mounted) return;
    showMark(
      context,
      IconValue(
        Icons.error_outline,
        error,
        semanticLabel: 'Install failed',
        color: statusColors(context).onStatus,
      ),
      error: true,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: installs,
    builder: (context, _) {
      final id = record.id;
      final button = _button(context, id);
      final flag = installs.flagOf(id);
      if (flag == null) return button;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.xs,
        children: [
          button,
          Icon(
            Icons.report_problem_outlined,
            key: ValueKey('autoinstall-flag-$id'),
            color: Theme.of(context).colorScheme.error,
            semanticLabel: flag,
          ),
        ],
      );
    },
  );

  Widget _button(BuildContext context, String id) =>
      switch (installs.actionOf(record)) {
        SourceAction.open => IconButton(
          key: ValueKey('open-$id'),
          icon: const Icon(Icons.open_in_new, semanticLabel: 'Open'),
          tooltip: 'Open',
          onPressed: () => installs.open(context, id),
        ),
        SourceAction.install => IconButton(
          key: ValueKey('install-$id'),
          icon: const Icon(Icons.download, semanticLabel: 'Install'),
          tooltip: 'Install',
          onPressed: () => _install(context),
        ),
        SourceAction.installing => IconButton(
          key: ValueKey('installing-$id'),
          icon: const SpokenLabel(
            semanticLabel: 'Installing',
            child: SizedBox.square(
              dimension: AppSpacing.md,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          tooltip: 'Installing',
          onPressed: null,
        ),
      };
}
