import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:kartka/library/library_routes.dart';
import 'package:kartka/library/state/library_controller.dart';
import 'package:kartka/library/state/library_deps.dart';
import 'package:kartka/library/state/notify_schedulers.dart';
import 'package:kartka/library/ui/category_picker_dialog.dart';
import 'package:kartka/library/ui/category_tabs.dart';
import 'package:kartka/library/ui/library_actions.dart';
import 'package:kartka/library/ui/library_grid.dart';
import 'package:kartka/library/ui/library_options_sheet.dart';
import 'package:kartka/library/ui/update_progress_strip.dart';
import 'package:material_ui/material_ui.dart';

/// The Library tab: category tabs over a cover grid, with search, sort,
/// filters and multi-select. Escape leaves selection or search.
class LibraryScreen extends StatefulWidget {
  /// Creates the screen over [deps].
  const new({required this.deps, super.key});

  /// Repositories, ports and clock.
  final LibraryDeps deps;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryController _c = LibraryController(
    widget.deps,
    schedule: beforeNextFrame,
    afterPaint: afterNextFrame,
  )..start();
  bool _searching = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _closeSearch() {
    setState(() => _searching = false);
    _c.query = _c.query.copyWith(search: '');
  }

  void _escape() {
    if (_c.selecting) {
      _c.clearSelection();
    } else if (_searching) {
      _closeSearch();
    }
  }

  Future<void> _remove() async {
    final messenger = ScaffoldMessenger.of(context);
    final batch = await _c.removeSelected();
    final n = batch.entries.length;
    if (!mounted) return;
    showMark(
      context,
      Row(
        children: [
          Expanded(
            child: _Mark(
              Icons.delete_outline,
              '$n',
              spoken: 'Removed $n from library',
            ),
          ),
          IconButton(
            color: Theme.of(context).colorScheme.onInverseSurface,
            icon: const Icon(Icons.undo, semanticLabel: 'Undo'),
            onPressed: () {
              messenger.hideCurrentSnackBar();
              unawaited(_c.restore(batch));
            },
          ),
        ],
      ),
    );
  }

  Future<void> _updateAll() async {
    final s = await widget.deps.updater!.updateAll();
    if (!mounted) return;
    final fresh = s.newChapters > 0;
    showMark(
      context,
      _Mark(
        fresh ? Icons.fiber_new_outlined : Icons.done_all,
        fresh ? '${s.newChapters}' : '',
        spoken: s.message,
      ),
    );
  }

  Future<void> _setCategories() async {
    final changes = await pickCategories(
      context,
      _c.categories,
      _c.selectionMembership(),
    );
    if (changes != null) await _c.setCategories(changes);
  }

  /// Tabs before the categories: 1 while "Default" shows, else 0.
  int get _lead => _c.hasDefaultTab ? 1 : 0;

  /// The selected tab: "Default" (when shown), then the categories.
  int get _tabIndex {
    final tab = _c.tab;
    if (tab == null) return 0;
    return _c.categories.indexWhere((c) => c.id == tab) + _lead;
  }

  void _selectTab(int i) => _c.query = i < _lead
      ? _c.query.copyWith(clearCategory: true)
      : _c.query.copyWith(categoryId: _c.categories[i - _lead].id);

  Widget? _tabs() {
    final cats = _c.categories;
    if (cats.isEmpty) return null;
    return CategoryTabs(
      labels: [if (_lead == 1) null, for (final c in cats) c.name],
      index: _tabIndex,
      onSelect: _selectTab,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(listenable: _c, builder: _page),
      ),
    );
  }

  Widget _page(BuildContext context, Widget? _) {
    final updater = widget.deps.updater;
    final tabs = _tabs();
    final actions = libraryActions(
      controller: _c,
      searching: _searching,
      onSearch: () => setState(() => _searching = true),
      onCloseSearch: _closeSearch,
      onOptions: () => unawaited(showLibraryOptions(context, _c)),
      onEditCategories: () => unawaited(context.push(libraryCategoriesRoute)),
      onSetCategories: () => unawaited(_setCategories()),
      onRemove: () => unawaited(_remove()),
      onUpdateAll: updater == null ? null : () => unawaited(_updateAll()),
    );
    // A wide window has the buttons beside the categories, at no cost in
    // height; else they stand under the covers, which never scroll.
    final beside = tabs != null && MediaQuery.widthOf(context) >= 600;
    return AppPage(
      name: 'Library',
      tabs: tabs,
      actions: beside ? actions : const [],
      body: Column(
        children: [
          if (_searching && !_c.selecting)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(
                    Icons.search,
                    semanticLabel: 'Search library',
                  ),
                ),
                onChanged: (s) => _c.query = _c.query.copyWith(search: s),
              ),
            ),
          if (updater != null) UpdateProgressStrip(updater),
          Expanded(
            // Sideways swipes page the grid; categories switch by tapping
            // their tab.
            child: LibraryGrid(
              controller: _c,
              onRefresh: updater == null ? null : _updateAll,
              actions: beside ? const [] : actions,
            ),
          ),
        ],
      ),
    );
  }
}

/// A snackbar glyph and count; [spoken] is the old sentence.
class _Mark extends StatelessWidget {
  const new(this.icon, this.count, {required this.spoken});

  final IconData icon;
  final String count;
  final String spoken;

  @override
  Widget build(BuildContext context) => SpokenLabel(
    semanticLabel: spoken,
    child: ExcludeSemantics(
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: AppSpacing.sm),
          Text(count),
        ],
      ),
    ),
  );
}
