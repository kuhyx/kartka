import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/app/settings_stores.dart';
import 'package:kartka/app/until_foreground.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/startup_marks.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/core/updates/chapter_backfill.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/library/cover_backfill.dart';
import 'package:kartka/library/cover_finder.dart';
import 'package:kartka/library/data/lww.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/library/library_routes.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/library/repository_decorator.dart';
import 'package:kartka/library/state/auto_shelver.dart';
import 'package:kartka/library/state/library_deps.dart';
import 'package:kartka/library/state/library_load_probe.dart';
import 'package:kartka/library/ui/categories_screen.dart';
import 'package:kartka/library/ui/library_screen.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/platform/platform.dart';

/// The library part: the Library tab, category management, and the one
/// [LibraryRepositories] accessor every other part takes repositories from.
KartkaFeature libraryFeature(KartkaEnv env) {
  final platform = env.platform;
  final repos = LibraryRepositories(
    platform.kv,
    decorators: () => env.registry.all<RepositoryDecorator>(),
  );
  PageImageLoader? images;
  // One cover cache for the Library and Browse grids (and their remounts).
  final finder = CoverFinder(
    load: (url) =>
        (images ??= _images(env)).load(PageRef(index: 0, imageUrl: url)),
    kv: platform.kv,
    entries: () => repos.library.watch().first,
    source: (id) => _listedSource(env, id),
    hasExtensions: platform.extensions != null,
    lookups: () => env.registry.all<TitleLookup>(),
  );
  final covers = CoverCache(load: finder.get, store: platform.cache);
  final fill = CoverBackfill(
    missing: finder.missing,
    fetch: covers.get,
    foreground: finder.hasExtensions ? untilForeground : null,
  );
  // Shared by auto-shelving and duplicate merging (audit 53c9b0fa, 5a + 6).
  final quiet = UserQuiet();
  final backfill = ChapterBackfill(
    checker: () => env.registry.maybe<ChapterUpdateChecker>(),
    local: platform.kv,
    log: DiagnosticsLog.of(platform.diagnostics),
    clock: utcNow,
    quiet: quiet,
  );
  // One per launch: the memory syncs (§16), the start-up gate does not.
  final shelver = AutoShelver(
    repos: repos,
    facts: () => env.registry.maybe<ShelfFactsLookup>() ?? const NoShelfFacts(),
    memory: syncedKv(env),
    local: platform.kv,
    updater: () => env.registry.maybe<LibraryUpdater>(),
    log: DiagnosticsLog.of(platform.diagnostics),
    backfill: () => backfill,
  );
  LibraryDeps? cached;
  // Built on first use: the registry is complete only after every factory.
  final probe = LibraryLoadProbe(
    StartupMarks.launch,
    ErrorReporter.of(DiagnosticsLog.of(platform.diagnostics)),
  );
  LibraryDeps deps() => cached ??= _deps(env, repos, covers, shelver, probe);
  return KartkaFeature(
    id: 'library',
    services: [repos, covers, shelver, backfill, fill, quiet],
    tabs: {KartkaTab.library: (_) => LibraryScreen(deps: deps())},
    routes: [
      GoRoute(
        path: libraryCategoriesRoute,
        builder: (_, _) => CategoriesScreen(deps: deps()),
      ),
    ],
  );
}

/// The source [id] once a provider lists it; throws when none does in 30 s
/// (a cold start lists the extensions after the first covers are asked for).
Future<MangaSource> _listedSource(KartkaEnv env, String id) {
  final found = Completer<MangaSource>();
  final subs = <StreamSubscription<void>>[];
  void stop() {
    for (final s in subs) {
      s.cancel().ignore();
    }
  }

  final timer = Timer(const Duration(seconds: 30), () {
    if (!found.isCompleted) found.completeError(UnknownSourceError(id));
    stop();
  });
  for (final p in env.registry.all<SourceProvider>()) {
    subs.add(
      p.watch().listen((sources) {
        final hit = sources.where((s) => s.ref.id == id).firstOrNull;
        if (hit == null || found.isCompleted) return;
        found.complete(hit);
        timer.cancel();
        stop();
      }, onError: (Object _) {}),
    );
  }
  if (found.isCompleted) stop(); // A provider that answered inside listen.
  return found.future;
}

/// Read lazily: the image headers come from the finished registry.
PageImageLoader _images(KartkaEnv env) => PageImageLoader(
  http: env.platform.http,
  blobs: env.platform.blobs,
  imageHeaders: env.registry.all<ImageHeaders>(),
  extensions: env.platform.extensions,
);

LibraryDeps _deps(
  KartkaEnv env,
  LibraryRepositories repos,
  CoverCache covers,
  AutoShelver shelver,
  LibraryLoadProbe probe,
) {
  final registry = env.registry;
  return LibraryDeps(
    repos: repos,
    unread: registry.maybe<UnreadCounts>() ?? const NoUnreadCounts(),
    downloaded:
        registry.maybe<DownloadedLookup>() ?? const NoDownloadedLookup(),
    tracked: registry.maybe<TrackedLookup>() ?? const NoTrackedLookup(),
    sourceProviders: registry.all<SourceProvider>(),
    coverLoader: covers.get,
    updater: registry.maybe<LibraryUpdater>(),
    onFirstLoad: () {
      probe.shown();
      unawaited(shelver.start());
      for (final task in registry.all<LibraryStartTask>()) {
        unawaited(task.start());
      }
    },
  );
}
