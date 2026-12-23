import 'package:design_system/design_system.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/core/ui/snack_mark.dart';
import 'package:material_ui/material_ui.dart';

/// What holding a page opens: a sheet whose one button runs [save], then
/// says where the image went (the folder [save] answers) or why it did not.
Future<void> showPageSaveSheet(
  BuildContext context, {
  required Future<String> Function() save,
}) async {
  final chosen = await showModalBottomSheet<bool>(
    context: context,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filled(
              style: IconButton.styleFrom(minimumSize: const Size.square(56)),
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.save_alt, semanticLabel: 'Save image'),
              tooltip: 'Save image',
            ),
          ],
        ),
      ),
    ),
  );
  if (chosen != true) return;
  try {
    final folder = await save();
    if (!context.mounted) return;
    showMark(
      context,
      Row(
        children: [
          const Icon(Icons.check, semanticLabel: 'Saved'),
          const SizedBox(width: AppSpacing.sm),
          Flexible(child: Text(folder)),
        ],
      ),
    );
  } on Object catch (e) {
    if (context.mounted) {
      showError(context, 'Save failed: ${redactUrlQueries('$e')}');
    }
  }
}
