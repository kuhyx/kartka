import 'package:design_system/design_system.dart';
import 'package:kartka/library/state/library_deps.dart';
import 'package:kartka/library/state/library_item.dart';
import 'package:kartka/library/ui/library_cover.dart';
import 'package:material_ui/material_ui.dart';

/// Height of a cell's one-line title row, from the real font and text
/// scale (the test font differs from Roboto, so no fixed number fits both).
double libraryLabelHeight(BuildContext context) {
  final painter = TextPainter(
    text: TextSpan(text: 'Ag', style: Theme.of(context).textTheme.labelLarge),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height + 2 * AppSpacing.sm;
}

/// One cover in the Library grid: title, unread badge, selection state.
///
/// A focus stop with a visible accent ring; Enter/Space activate [onTap],
/// long-press and secondary click call [onSelect] (the screen also offers a
/// keyboard path into selection, so long-press is never the only one).
class LibraryCell extends StatefulWidget {
  /// Creates a cell.
  const new({
    required this.item,
    required this.selected,
    required this.onTap,
    required this.onSelect,
    this.coverLoader,
    super.key,
  });

  /// The entry.
  final LibraryItem item;

  /// Whether it is in the multi-selection.
  final bool selected;

  /// Open (or toggle, while selecting).
  final VoidCallback onTap;

  /// Toggle selection.
  final VoidCallback onSelect;

  /// Cover loader.
  final CoverLoader? coverLoader;

  @override
  State<LibraryCell> createState() => _LibraryCellState();
}

class _LibraryCellState extends State<LibraryCell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (f) => setState(() => _focused = f),
      child: AppCard(
        selected: widget.selected || _focused,
        padding: EdgeInsets.zero,
        child: Semantics(
          selected: widget.selected,
          child: AppTap(
            onTap: widget.onTap,
            onLongPress: widget.onSelect,
            onSecondaryTap: widget.onSelect,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      LibraryCover(
                        url: item.coverUrl,
                        title: item.title,
                        loader: widget.coverLoader,
                      ),
                      if (item.unreadCount > 0)
                        Positioned(
                          top: AppSpacing.xs,
                          left: AppSpacing.xs,
                          child: Badge(label: Text('${item.unreadCount}')),
                        ),
                      if (!item.sourceAvailable)
                        Positioned(
                          bottom: AppSpacing.xs,
                          right: AppSpacing.xs,
                          child: AppCard(
                            // A fill of its own: seen on any cover art.
                            padding: EdgeInsets.zero,
                            child: Icon(
                              Icons.cloud_off,
                              color: context.statusColors.warning,
                              semanticLabel: 'Source unavailable',
                            ),
                          ),
                        ),
                      if (widget.selected)
                        Positioned(
                          top: AppSpacing.xs,
                          right: AppSpacing.xs,
                          child: AppCard(
                            // A fill of its own: seen on any cover art.
                            padding: EdgeInsets.zero,
                            child: Icon(
                              Icons.check_circle,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
