import 'package:kartka/library/state/library_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The Library's buttons in its three modes: normal, searching, selecting.
/// While selecting, the count of the picked entries comes first.
List<Widget> libraryActions({
  required LibraryController controller,
  required bool searching,
  required VoidCallback onSearch,
  required VoidCallback onCloseSearch,
  required VoidCallback onOptions,
  required VoidCallback onEditCategories,
  required VoidCallback onSetCategories,
  required VoidCallback onRemove,
  VoidCallback? onUpdateAll,
}) {
  final c = controller;
  if (c.selecting) {
    return [
      Text(
        '${c.selected.length}',
        semanticsLabel: '${c.selected.length} selected',
      ),
      IconButton(
        icon: const Icon(Icons.close, semanticLabel: 'Exit selection'),
        onPressed: c.clearSelection,
      ),
      IconButton(
        icon: const Icon(Icons.select_all, semanticLabel: 'Select all'),
        tooltip: 'Select-all',
        onPressed: c.selectAllVisible,
      ),
      IconButton(
        icon: const Icon(Icons.label_outline, semanticLabel: 'Set categories'),
        tooltip: 'Categories',
        onPressed: c.selected.isEmpty ? null : onSetCategories,
      ),
      IconButton(
        icon: const Icon(
          Icons.delete_outline,
          semanticLabel: 'Remove from library',
        ),
        tooltip: 'Remove',
        onPressed: c.selected.isEmpty ? null : onRemove,
      ),
    ];
  }
  return [
    if (searching)
      IconButton(
        icon: const Icon(Icons.close, semanticLabel: 'Close search'),
        tooltip: 'Close',
        onPressed: onCloseSearch,
      )
    else
      IconButton(
        icon: const Icon(Icons.search, semanticLabel: 'Search'),
        tooltip: 'Search',
        onPressed: onSearch,
      ),
    if (onUpdateAll != null)
      IconButton(
        icon: const Icon(Icons.refresh, semanticLabel: 'Update library'),
        tooltip: 'Update',
        onPressed: onUpdateAll,
      ),
    IconButton(
      icon: const Icon(Icons.filter_list, semanticLabel: 'Sort and filter'),
      tooltip: 'Filter',
      onPressed: onOptions,
    ),
    IconButton(
      icon: const Icon(Icons.checklist, semanticLabel: 'Select'),
      tooltip: 'Select',
      onPressed: c.startSelecting,
    ),
    IconButton(
      icon: const Icon(Icons.label, semanticLabel: 'Edit categories'),
      tooltip: 'Categories',
      onPressed: onEditCategories,
    ),
  ];
}
