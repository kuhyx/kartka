import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// design_system's `FitGrid` (v0.3.0) with two fixes the phone showed:
/// a gap above the page dots, so the last row's edge and shadow are not
/// cut, and a "3 / 65" counter once there are more pages than dots fit
/// across (a 778-manga library overflowed the dots row). Same contract:
/// square cells sized from the box, never a vertical scroll, overflow on
/// horizontal pages. Upstream the fixes to design_system and delete this.
class FitPages extends StatefulWidget {
  /// Creates the grid.
  const new({
    required this.itemCount,
    required this.itemBuilder,
    this.columns = 3,
    this.labelHeight = 0,
    this.minSquare = 1,
    this.minHeight = 0,
    this.spacing = AppSpacing.sm,
    this.padding = const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    this.trailing = const [],
    super.key,
  });

  /// Number of items across all pages.
  final int itemCount;

  /// Builds item `index`, counted over all pages; fills the given cell.
  final IndexedWidgetBuilder itemBuilder;

  /// Least cells per row; a wide window gets more, so that no cell is wider
  /// than [maxCell].
  final int columns;

  /// Height reserved under each square, for a caption.
  final double labelHeight;

  /// Least square side, as a fraction of the column width.
  final double minSquare;

  /// Least cell height, for a cell of text that must hold it at any size.
  final double minHeight;

  /// Gap between cells, both ways, and above the page indicator.
  final double spacing;

  /// Space around the cells.
  final EdgeInsets padding;

  /// Buttons of the page. A grid never scrolls, so floating ones would cover
  /// a cover for good: they share the row of the page dots, under the grid.
  final List<Widget> trailing;

  /// Widest cell. Three covers across a 4K window were 1240 px wide each, and
  /// a browser without WebGL (LibreWolf) took 1.3 s to draw them (1c330555).
  static const maxCell = 280.0;

  @override
  State<FitPages> createState() => _FitPagesState();
}

const double _dotSize = AppSpacing.sm;
const double _dotStep = _dotSize + 2 * AppSpacing.xs;
const double _dotsHeight = AppSpacing.md + AppSpacing.xs;

class _FitPagesState extends State<FitPages> {
  final _controller = PageController();
  var _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _rowHeight =>
      widget.trailing.isEmpty ? _dotsHeight : kMinInteractiveDimension;

  double get _indicator => _rowHeight + widget.spacing;

  int _rowsFor(double height, double cellHeight) => math.max(
    1,
    ((height + widget.spacing) / (cellHeight + widget.spacing)).floor(),
  );

  int _pagesFor(int perPage) =>
      math.max(1, (widget.itemCount / perPage).ceil());

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = widget;
      final inner = box.maxWidth - w.padding.horizontal;
      final columns = math.max(
        w.columns,
        ((inner + w.spacing) / (FitPages.maxCell + w.spacing)).ceil(),
      );
      final cellW = (inner - w.spacing * (columns - 1)) / columns;
      final height = box.maxHeight - w.padding.vertical;
      final minCellH = math.max(
        cellW * w.minSquare + w.labelHeight,
        w.minHeight,
      );
      var rows = _rowsFor(height, minCellH);
      if (w.trailing.isNotEmpty || _pagesFor(rows * columns) > 1) {
        rows = _rowsFor(height - _indicator, minCellH);
      }
      final perPage = rows * columns;
      final count = _pagesFor(perPage);
      final indicator = count > 1 || w.trailing.isNotEmpty;
      final pageHeight = height - (indicator ? _indicator : 0);
      final cellH = math.max(
        minCellH,
        (pageHeight + w.spacing) / rows - w.spacing,
      );
      final current = math.min(_page, count - 1);
      return Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: count,
              onPageChanged: (p) => setState(() => _page = p),
              itemBuilder: (context, p) => Padding(
                padding: w.padding,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topCenter,
                  child: _pageOf(
                    p * perPage,
                    rows,
                    columns,
                    Size(cellW, cellH),
                  ),
                ),
              ),
            ),
          ),
          if (indicator) ...[
            SizedBox(height: w.spacing),
            SizedBox(
              height: _rowHeight,
              child: Row(
                children: [
                  Expanded(
                    child: count > 1
                        ? _indicatorFor(context, count, current)
                        : const SizedBox.shrink(),
                  ),
                  ...w.trailing,
                ],
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _indicatorFor(BuildContext context, int count, int current) =>
      LayoutBuilder(
        builder: (context, box) => count * _dotStep <= box.maxWidth
            ? _Dots(count: count, current: current)
            : Center(
                child: Text(
                  '${current + 1} / $count',
                  key: const ValueKey<String>('fit-grid-pages'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
      );

  Widget _pageOf(int first, int rows, int columns, Size cell) {
    final w = widget;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: w.spacing,
      children: [
        for (var r = 0; r < rows; r++)
          Row(
            spacing: w.spacing,
            children: [
              for (var c = 0; c < columns; c++)
                SizedBox.fromSize(
                  size: cell,
                  child: first + r * columns + c < w.itemCount
                      ? w.itemBuilder(context, first + r * columns + c)
                      : null,
                ),
            ],
          ),
      ],
    );
  }
}

class _Dots extends StatelessWidget {
  const new({required this.count, required this.current});

  final int count;
  final int current;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: AppDot(
                key: ValueKey<String>('fit-grid-dot-$i'),
                color: i == current ? scheme.primary : scheme.outlineVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// [child] with the page's buttons in a row under it, for the states of a
/// grid page that show no [FitPages].
class ActionRowUnder extends StatelessWidget {
  /// Creates the column.
  const new({required this.actions, required this.child, super.key});

  /// The page's buttons.
  final List<Widget> actions;

  /// The content.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return child;
    return Column(
      children: [
        Expanded(child: child),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
      ],
    );
  }
}
