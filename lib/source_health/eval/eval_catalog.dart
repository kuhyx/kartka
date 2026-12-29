import 'package:kartka/source_health/model/metrics.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';
import 'package:kartka/sources/suwayomi/suwayomi_mappers.dart';

/// The languages a source is checked in.
const evalLangs = {'en', 'ja', 'all'};

/// Sources that are checked together: those of one extension, or one
/// built-in source.
class EvalUnit {
  /// Creates a unit.
  const new(this.sources, {this.entry});

  /// What the sources are called; metrics, if any, are the last run's.
  final List<SourceHealthRecord> sources;

  /// The extension in the store; null for a built-in source.
  final RepoExtension? entry;
}

/// Everything to check: the built-in sources of the last results [known],
/// and every source of the [store] in [evalLangs] that was not [rejected]
/// for good.
List<EvalUnit> evalUnits({
  required List<SourceHealthRecord> known,
  required List<RepoExtension> store,
  required Set<String> rejected,
}) {
  final byId = {for (final r in known) r.id: r};
  final units = [
    for (final r in known)
      if (r.origin == 'native') EvalUnit([r]),
  ];
  for (final e in store) {
    final sources = [
      for (final MapEntry(key: id, value: lang) in e.sourceLangs.entries)
        if (evalLangs.contains(lang) && !rejected.contains(kartkaSourceId(id)))
          _named(kartkaSourceId(id), lang, e, byId[kartkaSourceId(id)]),
    ];
    if (sources.isNotEmpty) units.add(EvalUnit(sources, entry: e));
  }
  return units;
}

SourceHealthRecord _named(
  String id,
  String lang,
  RepoExtension e,
  SourceHealthRecord? last,
) => SourceHealthRecord(
  id: id,
  name: last?.name ?? e.name,
  lang: lang,
  origin: 'suwayomi',
  pkg: e.pkg,
  availability: last?.availability ?? const AvailabilityMetric(keiyoushi: true),
  unreachable: last?.unreachable ?? false,
);
