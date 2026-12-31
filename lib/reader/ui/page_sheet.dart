import 'package:design_system/design_system.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/platform/translate_refusal.dart';
import 'package:material_ui/material_ui.dart';

/// What holding a page opens: one button runs [save], the other [translate],
/// or [original] when the page is shown in English already.
Future<void> showPageSheet(
  BuildContext context, {
  required Future<String> Function() save,
  required Future<void> Function() translate,
  VoidCallback? original,
}) async {
  final run = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filled(
              onPressed: () =>
                  Navigator.of(sheet).pop(() => _save(context, save)),
              icon: const Icon(Icons.save_alt, semanticLabel: 'Save image'),
              tooltip: 'Save',
            ),
            const SizedBox(width: AppSpacing.lg),
            if (original == null)
              IconButton.filled(
                onPressed: () =>
                    Navigator.of(sheet)
                        .pop(() => _translate(context, translate)),
                icon: const Icon(Icons.translate, semanticLabel: 'Translate'),
                tooltip: 'Translate',
              )
            else
              IconButton.filled(
                onPressed: () =>
                    Navigator.of(sheet).pop(() async => original()),
                icon: const Icon(Icons.undo, semanticLabel: 'Original'),
                tooltip: 'Original',
              ),
          ],
        ),
      ),
    ),
  );
  await run?.call();
}

/// Says where the image went (the folder [save] answers) or why it did not.
Future<void> _save(BuildContext context, Future<String> Function() save) async {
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

/// The page itself shows that it worked. A [TranslateRefusal] is told in a
/// neutral bar: the danger hue would file an error report.
Future<void> _translate(
  BuildContext context,
  Future<void> Function() translate,
) async {
  try {
    await translate();
  } on TranslateRefusal catch (e) {
    if (context.mounted) showMark(context, Text(e.word));
  } on Object catch (e) {
    if (context.mounted) {
      showError(context, 'Translation failed: ${redactUrlQueries('$e')}');
    }
  }
}

/// The wait for the PC, at the top of the reader: the page stays readable.
class TranslatingBar extends StatelessWidget {
  /// Creates the bar.
  const new({super.key});

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment.topCenter,
    child: SafeArea(
      child: Padding(
        padding: EdgeInsets.all(AppSpacing.sm),
        child: AppCard(
          padding: EdgeInsets.all(AppSpacing.sm),
          child: AppProgress(semanticsLabel: 'Translating'),
        ),
      ),
    ),
  );
}
