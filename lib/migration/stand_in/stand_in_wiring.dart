import 'package:kartka/app/feature.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/migration/address_name.dart';
import 'package:kartka/migration/auto/auto_lookup.dart';
import 'package:kartka/migration/better/better_match.dart';
import 'package:kartka/migration/better/better_wiring.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/first_value.dart';
import 'package:kartka/migration/stand_in/stand_in_reader.dart';
import 'package:kartka/source_health/feed/source_health_feed.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/install/keep_reconciler.dart';

/// MangaDex's source id: asked first, as it needs no extension, so nothing
/// a site's protection can stop.
const _mangadex = 'mangadex';

/// Sources one search for a stand-in goes through at most: MangaDex, the best
/// source and the stand-ins the auto-install keeps ([maxStandInInstalls]).
const int maxStandInTargets = maxStandInInstalls + 2;

/// Someone waits on a page: a lookup that is not in by then is left out.
const _wait = Duration(seconds: 3);

/// The app's [StandInReader]. The registry is read lazily: it completes
/// after every factory ran.
StandInReader standInReader(KartkaEnv env) => StandInReader(
  targets: (own) => standInTargets(env.registry, own),
  entryOf: (key) async {
    final library = env.registry.maybe<LibraryRepositories>()?.library;
    if (library == null) return null;
    final all = await firstValue(library.watch());
    return all.where((e) => e.key == key).firstOrNull;
  },
  stored: (key) async => await env.registry.maybe<DupeFactsLookup>()?.of(key),
  known: (entry) => lookupFacts(
    env.registry.maybe<TitleLookup>(),
    entry.title,
    others: addressNames(entry.mangaUrl).take(1).toList(),
  ).timeout(_wait * 2, onTimeout: () => null),
  numberOf: (key, chapterUrl) async {
    final repos = env.registry.maybe<LibraryRepositories>();
    if (repos == null) return null;
    final at = await firstValue(repos.progress.watch(key));
    return at?.chapterUrl == chapterUrl ? at?.chapterNumber : null;
  },
  kv: env.platform.kv,
);

/// Where a manga of the source [own] may be read instead: MangaDex, then
/// the automatic migration's targets in their order.
Future<List<MangaSource>> standInTargets(
  KartkaRegistry registry,
  String own,
) async {
  final feed = registry.maybe<SourceHealthFeed>();
  final (records, meta, installed) = await (
    healthRecords(feed, timeout: _wait),
    healthMeta(feed, timeout: _wait),
    installedSources(registry, timeout: _wait),
  ).wait;
  final byId = {for (final s in installed) s.ref.id: s};
  final ranked = rankedTargets(
    records,
    byId,
    flagOf: (id) => registry.maybe<KeepReconciler>()?.flagOf(id),
    rejected: meta?.rejectedIds ?? const {},
  );
  final ids = {_mangadex, for (final t in ranked) t.record.id}..remove(own);
  return [for (final id in ids) ?byId[id]].take(maxStandInTargets).toList();
}
