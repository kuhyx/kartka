import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// Word-free stand-in for design_system's `confirmDestructive`.
///
/// The dialog shows [icon] in the error colour; the old question survives as
/// [semanticLabel] for screen readers and tests. Returns true only when the
/// user taps the confirm button ([confirmIcon], spoken as [confirmSemanticLabel]).
/// A non-zero [count] (e.g. library titles affected) badges the icon.
Future<bool> confirmMark(
  BuildContext context, {
  required IconData icon,
  required String semanticLabel,
  IconData confirmIcon = Icons.delete_outline,
  String confirmSemanticLabel = 'Delete',
  int count = 0,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Center(
        child: Badge.count(
          count: count,
          isLabelVisible: count > 0,
          child: Icon(
            icon,
            size: 48,
            // The dialog's own context: the ink follows a theme switch.
            color: Theme.of(dialog).colorScheme.error,
            semanticLabel: semanticLabel,
          ),
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.close, semanticLabel: 'Cancel'),
          tooltip: 'Cancel',
          onPressed: () => Navigator.of(dialog).pop(false),
        ),
        IconButton.filled(
          style: AppButton.filled(AppButtonTone.danger),
          icon: Icon(confirmIcon, semanticLabel: confirmSemanticLabel),
          tooltip: 'Confirm',
          onPressed: () => Navigator.of(dialog).pop(true),
        ),
      ],
    ),
  );
  return ok ?? false;
}
