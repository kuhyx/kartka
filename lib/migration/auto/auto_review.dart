import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:go_router/go_router.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/migration/auto/auto_misses.dart';
import 'package:kartka/migration/better/better_wiring.dart';
import 'package:kartka/migration/first_value.dart';
import 'package:kartka/migration/migration_deps.dart';
import 'package:kartka/migration/walk/page_previews.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:material_ui/material_ui.dart';

/// Route of the review of the automatic run's weak misses: the walk over
/// only those entries, to look at their alternatives and move them by hand.
const String autoReviewRoute = '/more/migrate-review';

/// The [autoReviewRoute] walk over [reviewKeys] of [local].
GoRoute autoReviewGoRoute(
  KartkaRegistry Function() registry,
  MigrationDeps Function() deps,
  KeyValueStore local, {
  PageBytes? pages,
  void Function()? cancelAhead,
}) => GoRoute(
  path: autoReviewRoute,
  builder: (_, _) => _ReviewWalk(
    keys: () async => await reviewKeys(local, await _libraryKeys(deps())),
    walk: (keys) => migrationWalk(
      registry(),
      deps(),
      onlyKeys: keys,
      pages: pages,
      cancelAhead: cancelAhead,
    ),
  ),
);

Future<List<String>> _libraryKeys(MigrationDeps deps) async => [
  for (final e in await firstValue(deps.library.watch())) e.key,
];

/// Reads the keys once, then shows the walk built once (a rebuild must
/// not make a second controller).
class _ReviewWalk extends StatefulWidget {
  const new({required this.keys, required this.walk});

  final Future<Set<String>> Function() keys;
  final Widget Function(Set<String> keys) walk;

  @override
  State<_ReviewWalk> createState() => _ReviewWalkState();
}

class _ReviewWalkState extends State<_ReviewWalk> {
  Widget? _walk;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.keys().then((keys) {
        if (mounted) setState(() => _walk = widget.walk(keys));
      }),
    );
  }

  @override
  Widget build(BuildContext context) =>
      _walk ?? const Scaffold(body: Center(child: AppProgress()));
}

/// The More tile opening [autoReviewRoute], with the count of entries to
/// review; hidden when there are none.
class AutoReviewTile extends StatefulWidget {
  /// A tile over the misses in [local] still in the library of [deps].
  const new({required this.deps, required this.local, super.key});

  /// Where the library is read.
  final MigrationDeps Function() deps;

  /// Where the last run's misses are kept.
  final KeyValueStore local;

  @override
  State<AutoReviewTile> createState() => _AutoReviewTileState();
}

class _AutoReviewTileState extends State<AutoReviewTile> {
  int _count = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final keys = await reviewKeys(
      widget.local,
      await _libraryKeys(widget.deps()),
    );
    if (mounted) setState(() => _count = keys.length);
  }

  Future<void> _open() async {
    await context.push(autoReviewRoute);
    await _read();
  }

  @override
  Widget build(BuildContext context) => _count == 0
      ? const SizedBox.shrink()
      : ListTile(
          leading: const Icon(
            Icons.rule,
            semanticLabel:
                'Review weak matches. Entries the automatic migration '
                'left, to compare and move by hand',
          ),
          trailing: Text('$_count'),
          onTap: () => unawaited(_open()),
        );
}
