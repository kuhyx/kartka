import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells [onSeen] which rows of the sliver list under [list] are on screen
/// each time [child] stops scrolling.
class RowsSeen extends StatelessWidget {
  /// Watches [child].
  const new({
    required this.list,
    required this.onSeen,
    required this.child,
    super.key,
  });

  /// The key of the `SliverList` inside [child].
  final GlobalKey list;

  /// The indexes of the rows on screen, top to bottom.
  final void Function(List<int> rows) onSeen;

  /// The scroll view.
  final Widget child;

  List<int> _onScreen() {
    final rows = list.currentContext?.findRenderObject();
    if (rows is! RenderSliverMultiBoxAdaptor || rows.geometry == null) {
      return const [];
    }
    final top = rows.constraints.scrollOffset;
    final bottom = top + rows.geometry!.paintExtent;
    final seen = <int>[];
    // Rows beyond the screen's edges are laid out too: skip them.
    for (var row = rows.firstChild; row != null; row = rows.childAfter(row)) {
      final at = rows.childScrollOffset(row);
      if (at == null || at >= bottom || at + row.size.height <= top) continue;
      seen.add(rows.indexOf(row));
    }
    return seen;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollEndNotification>(
        onNotification: (end) {
          if (end.metrics.axis == Axis.vertical) {
            // The last move is laid out in the frame after this.
            WidgetsBinding.instance
              ..addPostFrameCallback((_) {
                final seen = _onScreen();
                if (seen.isNotEmpty) onSeen(seen);
              })
              ..ensureVisualUpdate();
          }
          return false;
        },
        child: child,
      );
}
