import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/browse/manga_detail_slot.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/migration/auto/auto_review.dart';
import 'package:kartka/migration/auto/auto_wiring.dart';
import 'package:kartka/migration/better/better_wiring.dart';
import 'package:kartka/migration/dedupe/dedupe_wiring.dart';
import 'package:kartka/migration/migrate_button.dart';
import 'package:kartka/migration/migration_deps.dart';
import 'package:kartka/migration/stand_in/stand_in_wiring.dart';
import 'package:kartka/migration/walk/page_previews.dart';
import 'package:kartka/platform/image_headers.dart';
import 'package:kartka/platform/page_image.dart';
import 'package:kartka/tracking/common/chapter_url_resolver.dart';
import 'package:kartka/tracking/common/tracking_service.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kartka/migration/migrate_button.dart'
    show migrateRoute, migrateRouteFor;

/// The migration part: the one-by-one walk route, a More tile (the whole
/// library) and a manga-detail slot (that one entry); plus "Migrate to
/// better sources" (route and More tile: the entries that should move),
/// the review of the automatic run's weak misses (route and More tile),
/// two library start tasks: automatic duplicate merging and the automatic
/// move off bad sources, and the stand-ins the reader and the downloads
/// read when a source blocks this device.
KartkaFeature migrationFeature(KartkaEnv env) => KartkaFeature(
  id: 'migration',
  routes: [
    GoRoute(
      path: migrateRoute,
      builder: (_, state) {
        final keys = state.uri.queryParametersAll['key'] ?? const [];
        return migrationWalk(
          env.registry,
          _deps(env),
          onlyKeys: keys.isEmpty ? null : keys.toSet(),
          pages: _pages(env),
          cancelAhead: () => _cancelAhead(env),
        );
      },
    ),
    betterSourcesGoRoute(
      () => env.registry,
      () => _deps(env),
      pages: _pages(env),
      cancelAhead: () => _cancelAhead(env),
    ),
    autoReviewGoRoute(
      () => env.registry,
      () => _deps(env),
      env.platform.kv,
      pages: _pages(env),
      cancelAhead: () => _cancelAhead(env),
    ),
  ],
  settingsTiles: [
    (context) => ListTile(
      leading: const Icon(
        Icons.swap_horiz,
        semanticLabel:
            'Migrate the library one by one. Move entries, progress, '
            'categories and trackers to the best source',
      ),
      onTap: () => unawaited(context.push(migrateRoute)),
    ),
    betterSourcesTile,
    (_) => AutoReviewTile(deps: () => _deps(env), local: env.platform.kv),
  ],
  services: [
    _MigrateSlot(env),
    libraryDeduper(env, () => _deps(env)),
    autoMigrator(env, () => _deps(env)),
    standInReader(env),
  ],
);

void _cancelAhead(KartkaEnv env) =>
    unawaited(env.platform.extensions?.cancelAhead());

MigrationDeps _deps(KartkaEnv env) {
  final registry = env.registry;
  final repos = registry.maybe<LibraryRepositories>()!;
  return MigrationDeps(
    library: repos.library,
    categories: repos.categories,
    progress: repos.progress,
    backups: env.platform.diagnostics,
    tracking: registry.maybe<TrackingService>(),
    chapterNumbers: registry.maybe<ChapterUrlResolver>(),
  );
}

/// "Migrate" on the detail screen of a library entry.
class _MigrateSlot implements MangaDetailSlot {
  const new(this._env);

  final KartkaEnv _env;

  @override
  void opened(MangaKey key) {}

  @override
  void loaded(
    MangaKey key, {
    String? firstUnread,
    List<String> unreadRows = const [],
  }) {}

  @override
  Widget build(BuildContext context, MangaKey key, MangaDetails details) =>
      MigrateButton(
        library: _env.registry.maybe<LibraryRepositories>()!.library,
        mangaKey: key,
      );
}

/// Page bytes for the walk's previews, as the reader loads them (headers
/// read from the finished registry at each load).
PageBytes _pages(KartkaEnv env) =>
    (page) => PageImageLoader(
      http: env.platform.http,
      blobs: env.platform.blobs,
      imageHeaders: env.registry.all<ImageHeaders>(),
      extensions: env.platform.extensions,
    ).load(page);
