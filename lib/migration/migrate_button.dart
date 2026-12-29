import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:material_ui/material_ui.dart';

/// Route of the one-by-one migration of the whole library (More →
/// Migrate). The path keeps its old name: links to it stay valid.
const String migrateRoute = '/more/migrate-atsumaru';

/// [migrateRoute] walking only [keys] (the whole library when empty).
String migrateRouteFor(Iterable<MangaKey> keys) => Uri(
  path: migrateRoute,
  queryParameters: keys.isEmpty ? null : {'key': keys.toList()},
).toString();

/// "Migrate" for one manga, shown while [mangaKey] is in the library. Holds
/// its stream, so a rebuild of the detail screen does not resubscribe the
/// repository. Its own file so the detail screen can offer it without
/// importing the migration part.
class MigrateButton extends StatefulWidget {
  /// Moves [mangaKey] of [library].
  const new({required this.library, required this.mangaKey, super.key});

  /// Where the manga's entry lives.
  final LibraryRepository library;

  /// The manga to move.
  final MangaKey mangaKey;

  @override
  State<MigrateButton> createState() => _MigrateButtonState();
}

class _MigrateButtonState extends State<MigrateButton> {
  late final Stream<bool> _saved = widget.library.watch().map(
    (all) => all.any((e) => e.key == widget.mangaKey),
  );

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: _saved,
    builder: (context, saved) => saved.data ?? false
        ? IconButton(
            icon: const Icon(Icons.swap_horiz, semanticLabel: 'Migrate'),
            tooltip: 'Migrate',
            onPressed: () =>
                unawaited(context.push(migrateRouteFor([widget.mangaKey]))),
          )
        : const SizedBox.shrink(),
  );
}
