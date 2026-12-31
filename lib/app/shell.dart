import 'package:design_system/design_system.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:kartka/platform/open_link.dart';
import 'package:kartka/site_app.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// Label and icon of each shell tab, in [KartkaTab] order (the destinations
/// must line up with the router's branches).
const Map<KartkaTab, ({IconData icon, String semanticLabel})> tabInfo = {
  KartkaTab.library: (
    icon: Icons.collections_bookmark,
    semanticLabel: 'Library',
  ),
  KartkaTab.updates: (icon: Icons.new_releases, semanticLabel: 'Updates'),
  KartkaTab.browse: (icon: Icons.explore, semanticLabel: 'Browse'),
  KartkaTab.sources: (icon: Icons.insights, semanticLabel: 'Sources'),
  KartkaTab.more: (icon: Icons.more_horiz, semanticLabel: 'More'),
};

/// Width from which the tabs are at the top, not at the bottom.
const topTabsFrom = 840.0;

/// The app frame: the tabs at the bottom on phones, at the top on wide
/// windows.
///
/// Every tab starts below the status bar (a tab's own page then sees no
/// top inset, so nothing is padded twice).
///
/// Both are Material navigation widgets, so every tab is a focus stop and
/// activates with Enter/Space (DOCS-operability rule 1-2).
class KartkaShell extends StatelessWidget {
  /// Frames [shell]'s current branch.
  const new({required this.shell, super.key});

  /// go_router's branch navigator.
  final StatefulNavigationShell shell;

  void _go(int position) {
    final index = shellTabs[position].index;
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
  }

  /// Where the current branch sits among [shellTabs].
  int get _selected {
    final position = shellTabs.indexOf(KartkaTab.values[shell.currentIndex]);
    return position < 0 ? 0 : position;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= topTabsFrom;
    final tabs = [for (final t in shellTabs) tabInfo[t]!];
    // Labels stay spoken only: hidden, and no long-press tooltip.
    final places = [
      for (final t in tabs)
        NavigationDestination(
          icon: Icon(t.icon, semanticLabel: wide ? t.semanticLabel : null),
          label: wide ? '' : t.semanticLabel,
          tooltip: '',
        ),
    ];
    if (wide) {
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              AppPlaces(
                selectedIndex: _selected,
                onDestinationSelected: _go,
                destinations: places,
              ),
              Expanded(child: shell),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      // The bar keeps the bottom inset; the tabs only lose the top one.
      body: SafeArea(bottom: false, child: shell),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: _go,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        destinations: places,
      ),
    );
  }
}

/// Shown for a tab no feature has filled yet.
class TabPlaceholder extends StatelessWidget {
  /// Placeholder for [tab].
  const new(this.tab, {super.key});

  /// The unfilled tab.
  final KartkaTab tab;

  @override
  Widget build(BuildContext context) => EmptyMark(
    icon: tabInfo[tab]!.icon,
    semanticLabel: '${tabInfo[tab]!.semanticLabel} is not built yet',
  );
}

/// The More tab: every feature's settings tiles, in registry order.
class MoreTab extends StatelessWidget {
  /// Lists [tiles].
  const new({required this.tiles, super.key});

  /// Tile builders from the registry.
  final List<WidgetBuilder> tiles;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) {
      return const EmptyMark(
        icon: Icons.settings,
        semanticLabel: 'Nothing to configure yet',
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      children: [
        for (final tile in tiles) tile(context),
        // kuhy_credit's own launcher throws when no browser is installed.
        const Center(child: KuhyCredit(launcher: openLinkQuietly)),
      ],
    );
  }
}
