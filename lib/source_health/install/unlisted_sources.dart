import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/source_health/install/install_ports.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

/// Records for the [library] sources that [records] name no way to install:
/// a source rejected for good loses its published record, yet the entries
/// still on it need it. The package comes from the store [installer] reads
/// ([ExtensionSourceFinder]); sources already installed are not asked for,
/// so a phone that has them all never reads the store here. Empty when
/// [installer] cannot look one up, null when the read failed.
Future<List<SourceHealthRecord>?> unlistedSources(
  Object? installer,
  List<SourceHealthRecord> records,
  Set<String> library,
) async {
  if (installer is! ExtensionSourceFinder ||
      installer is! ExtensionSourceLister) {
    return const [];
  }
  final missing = library.difference({
    for (final r in records)
      if (r.pkg != null || r.plugin != null) r.id,
  });
  if (missing.isEmpty) return const [];
  try {
    final here = await (installer as ExtensionSourceLister).packageSources();
    missing.removeAll(here.values.expand((ids) => ids));
    if (missing.isEmpty) return const [];
    final found = await installer.packagesOf(missing);
    return [
      for (final MapEntry(key: id, value: pkg) in found.entries)
        SourceHealthRecord(
          id: id,
          name: id,
          pkg: pkg,
          verdict: HealthVerdict.cut,
        ),
    ];
  } on Object {
    return null;
  }
}
