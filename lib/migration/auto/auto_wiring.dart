import 'dart:async';

import 'package:kartka/app/feature.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/better/better_wiring.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/migration_deps.dart';
import 'package:kartka/migration/walk/walk_inputs.dart';
import 'package:kartka/source_health/feed/source_health_feed.dart';
import 'package:kartka/source_health/install/keep_reconciler.dart';

/// The app's [AutoMigrator]: the walk's health inputs, settled sources,
/// browse's stored facts, the shared update run, device-local gate.
/// The registry is read lazily: it completes after every factory ran.
AutoMigrator autoMigrator(KartkaEnv env, MigrationDeps Function() deps) {
  KartkaRegistry registry() => env.registry;
  return AutoMigrator(
    deps: deps,
    inputs: MigrationInputs(
      records: () => healthRecords(registry().maybe<SourceHealthFeed>()),
      sources: () async => const [],
      meta: () => healthMeta(registry().maybe<SourceHealthFeed>()),
      flagOf: (id) => registry().maybe<KeepReconciler>()?.flagOf(id),
    ),
    sources: () => settledSources(SourceRegistry.fromRegistry(registry())),
    stored: (key) async => await registry().maybe<DupeFactsLookup>()?.of(key),
    lookup: () => registry().maybe<TitleLookup>(),
    local: env.platform.kv,
    updater: () => registry().maybe<LibraryUpdater>(),
    quiet: () => registry().maybe<UserQuiet>(),
    log: DiagnosticsLog.of(env.platform.diagnostics),
  );
}

/// Every source of [sources] once each provider listed (the refreshable
/// ones re-listed); null when one has not listed within [timeout] (a
/// missing id could then be just late, and its entries would move for
/// nothing). Disposes [sources].
Future<List<MangaSource>?> settledSources(
  SourceRegistry sources, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  // A provider that is not refreshable (the plugins' JS engines) lists on
  // its own time: wait for every first list, not only the re-lists.
  final all = Completer<void>();
  final sub = sources.watch().listen((_) {
    if (sources.settled && !all.isCompleted) all.complete();
  });
  try {
    await sources.refresh().timeout(timeout, onTimeout: () => const []);
    if (!sources.settled) {
      await all.future.timeout(timeout, onTimeout: () {});
    }
    return sources.settled ? sources.current : null;
  } finally {
    await sub.cancel();
    unawaited(sources.dispose());
  }
}
