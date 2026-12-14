import 'dart:convert';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/key_value_store.dart';

/// Device-local key of the last finished run's misses: a JSON object of
/// entry key to cause (an `autoMissCauses` text).
const autoMigrateMissesKey = 'migration.auto.misses';

/// The causes whose entries had alternatives, only too weak (or listing
/// no chapters) to move on their own: the ones to review by hand.
const reviewCauses = {'only weak matches', 'strong matches list no chapters'};

/// The cause of an entry no better source has, though its own source is
/// installed: it stays readable there, so it is no failure to report.
const ownOnlyCause = 'only on its own source';

/// The cause of an entry no source has a title match for.
const noTitleCause = 'no title match on any source';

/// The cause of an entry the run could not look up because the environment
/// was down (no network or DNS, server or upstream down; 2209b3d8): not a
/// bug, so outside `autoMissFaults` and left out of the summary's labels.
const offlineCause = 'network or server unreachable';

/// The sources of the last run's entries that no better source has
/// ([noTitleCause], [ownOnlyCause]): their only home, kept installed.
Future<Set<String>> soleHomeSources(KeyValueStore local) async => {
  for (final MapEntry(:key, :value) in (await readAutoMisses(local)).entries)
    if ((value == noTitleCause || value == ownOnlyCause) && key.contains('|'))
      splitMangaKey(key).$1,
};

/// Stores [misses] (entry key to cause) as the last run's.
Future<void> saveAutoMisses(
  KeyValueStore local,
  Map<MangaKey, String> misses,
) => local.set(autoMigrateMissesKey, jsonEncode(misses));

/// The last run's misses; empty before the first run or when unreadable.
Future<Map<MangaKey, String>> readAutoMisses(KeyValueStore local) async {
  final text = await local.get(autoMigrateMissesKey);
  if (text == null) return const {};
  try {
    final map = jsonDecode(text);
    if (map is! Map<String, Object?>) return const {};
    return {
      for (final MapEntry(:key, :value) in map.entries)
        if (value is String) key: value,
    };
  } on FormatException {
    return const {};
  }
}

/// The keys of the last run's misses to review ([reviewCauses]) that are
/// still in [library] (one moved since has a new key).
Future<Set<MangaKey>> reviewKeys(
  KeyValueStore local,
  Iterable<MangaKey> library,
) async {
  final misses = await readAutoMisses(local);
  return {
    for (final k in library)
      if (reviewCauses.contains(misses[k])) k,
  };
}
