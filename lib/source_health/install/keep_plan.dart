/// Pure planning steps of the Keep auto-install (`KeepReconciler`).
library;

import 'dart:math' as math;

import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/source_health/install/install_ports.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/source_health/ranking.dart';
import 'package:kartka/source_health/thresholds.dart';

/// The publish a snapshot belongs to: the run id, else (runs before the
/// meta node) the newest probe time; null when there is neither. Records
/// carrying `defaultScore` come from a run that also wrote meta, so a null
/// [meta] there means "not read yet": null, as `ScoredHealthFeed` reads it.
String? publishIdOf(List<SourceHealthRecord> records, SourceHealthMeta? meta) {
  if (meta != null) return meta.runId;
  if (records.any((r) => r.defaultScore != null)) return null;
  return lastEvaluated(records)?.toUtc().toIso8601String();
}

/// Prefix of a `soleHome` id among the library source ids the reconciler
/// sees (so a new sole home reruns it, as a new library source does).
const String soleHomeMark = 'home:';

/// The source ids marked [soleHomeMark] in [library].
Set<String> soleHomeOf(Set<String> library) => {
  for (final id in library)
    if (id.startsWith(soleHomeMark)) id.substring(soleHomeMark.length),
};

/// Whether a sole home in [library] has a `pkg` in [records] that is not in
/// [packages]: it was removed after the run that installed it. False when
/// [packages] could not be read.
bool missesSoleHome(
  List<SourceHealthRecord> records,
  Set<String> library,
  Set<String>? packages,
) {
  if (packages == null) return false;
  final homes = soleHomeOf(library);
  return records.any(
    (r) => r.pkg != null && homes.contains(r.id) && !packages.contains(r.pkg),
  );
}

/// Which rules [installTargets] follows: raised when they pick more, so a
/// publish that ran under the older ones runs once more.
const int installPlan = 2;

/// Stand-ins kept installed beside the `keep` and library sources.
const int maxStandInInstalls = 8;

/// The ids of the sources to have at hand for when a library source blocks
/// this device: of the [records] neither kept nor in the [library], the
/// [maxStandInInstalls] that hold the most titles. By titles and not by
/// rank, which lowers a source for holding what a better one has: that one
/// may be the blocked one. Never one [rejected] for good (those are
/// uninstalled), out of reach or in need of a browser.
Set<String> standInsOf(
  List<SourceHealthRecord> records,
  Set<String> library, {
  Set<String> rejected = const {},
}) {
  double held(SourceHealthRecord r) => r.coverage?.ratio ?? 0;
  final able = [
    for (final r in records)
      if (r.pkg != null &&
          held(r) >= HealthThresholds.minCoverageRatio &&
          r.verdict != HealthVerdict.keep &&
          !library.contains(r.id) &&
          !rejected.contains(r.id) &&
          !r.unreachable &&
          !r.needsBrowserEngine)
        r,
  ]..sort((a, b) => held(b).compareTo(held(a)));
  return {for (final r in able.take(maxStandInInstalls)) r.id};
}

/// What the auto-install keeps installed: every `keep` record, every record
/// of a source the library uses (any verdict: its entries need it) and the
/// [standInsOf] them (none [rejected]), each once.
List<SourceHealthRecord> installTargets(
  List<SourceHealthRecord> records,
  Set<String> library, {
  Set<String> rejected = const {},
}) {
  final wanted = {
    ...library,
    ...standInsOf(records, library, rejected: rejected),
  };
  return [
    for (final r in records)
      if (r.verdict == HealthVerdict.keep || wanted.contains(r.id)) r,
  ];
}

/// The installs [keep] needs, one group of records per install: records
/// with `pkg` whose package is not in [packages] (grouped by package: one
/// `all` extension serves many sources), else records with `plugin` whose
/// plugin is not in [plugins]. A null set is a side that could not be read:
/// nothing is planned there. `pkg` wins over `plugin`, as on the button.
/// Packages in [skipped] (uninstalled by the user) are never planned,
/// unless a record of theirs is in [soleHome]: a source that holds library
/// entries no better source has (they would be unreadable without it).
List<List<SourceHealthRecord>> planKeepInstalls(
  List<SourceHealthRecord> keep, {
  required Set<String>? packages,
  required Set<String>? plugins,
  Set<String> skipped = const {},
  Set<String> soleHome = const {},
}) {
  final jobs = <String, List<SourceHealthRecord>>{};
  for (final r in keep) {
    if (r.pkg case final pkg?) {
      if (packages != null &&
          !packages.contains(pkg) &&
          (!skipped.contains(pkg) || soleHome.contains(r.id))) {
        (jobs['pkg:$pkg'] ??= []).add(r);
      }
    } else if (r.plugin case final ref?) {
      if (plugins != null && !plugins.contains(ref.id)) {
        (jobs['plugin:${ref.id}'] ??= []).add(r);
      }
    }
  }
  return jobs.values.toList();
}

/// What [installer] reports as installed through [read]; null when no
/// installer is registered, it is not an [L], or the read failed (nothing
/// is planned on that side).
Future<Set<String>?> installedOf<L>(
  Object? installer,
  Future<Set<String>> Function(L lister) read,
) async {
  if (installer is! L) return null;
  try {
    return await read(installer);
  } on Object {
    return null;
  }
}

/// The packages on the [suwayomi] side and the plugin ids on the [plugins]
/// side, each from the side's lister ([installedOf]), never from the live
/// source list: a slow server lists none.
Future<(Set<String>?, Set<String>?)> installedOn(
  Object? suwayomi,
  Object? plugins,
) async => (
  await installedOf<InstalledExtensionLister>(
    suwayomi,
    (l) => l.installedPackages(),
  ),
  await installedOf<InstalledPluginLister>(
    plugins,
    (l) => l.installedPluginIds(),
  ),
);

/// Runs [run] over [items] with at most [width] in flight, in order.
Future<void> runPooled<T>(
  List<T> items,
  int width,
  Future<void> Function(T) run,
) async {
  var next = 0;
  Future<void> worker() async {
    while (next < items.length) {
      await run(items[next++]);
    }
  }

  await Future.wait([
    for (var i = 0; i < math.min(width, items.length); i++) worker(),
  ]);
}
