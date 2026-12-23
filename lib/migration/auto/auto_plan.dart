import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/better/better_match.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

/// One entry the automatic migration should move, and why.
typedef AutoItem = ({LibraryEntry entry, MoveReason reason});

/// What one automatic run works through: the entries to move (no source
/// first), the healthy sources they can move to and the cut ones that still
/// answer ([spares], for an entry with nothing left to read), best first.
typedef AutoPlan = ({
  List<AutoItem> items,
  List<MangaSource> targets,
  List<MangaSource> spares,
});

/// The plan for [entries] over the scored [records], the [installed]
/// sources, the auto-install [flagOf] and the [rejected] ids, as the
/// "Migrate to better sources" walk judges them (`moveReason`). A
/// `suwayomi:` entry counts as installed while no `suwayomi:` source is
/// (the server is down, not the source gone). A target is a ranked one
/// (`rankedTargets`) that itself has no move reason, a spare one whose only
/// reason is being cut.
AutoPlan planAutoMigration({
  required List<LibraryEntry> entries,
  required List<SourceHealthRecord> records,
  required Map<String, MangaSource> installed,
  required String? Function(String id) flagOf,
  Set<String> rejected = const {},
}) {
  final byId = {for (final r in records) r.id: r};
  final server = installed.keys.any((id) => id.startsWith('suwayomi:'));
  final items = <AutoItem>[
    for (final e in entries)
      if (moveReason(
            record: byId[e.sourceId],
            installed:
                installed.containsKey(e.sourceId) ||
                (!server && e.sourceId.startsWith('suwayomi:')),
            flag: flagOf(e.sourceId),
            rejected: rejected.contains(e.sourceId),
          )
          case final r?)
        (entry: e, reason: r),
  ];
  final ranked = rankedTargets(
    records,
    installed,
    flagOf: flagOf,
    rejected: rejected,
  );
  List<MangaSource> leftFor(MoveReason? reason) => [
    for (final t in ranked)
      if (moveReason(record: t.record, installed: true) == reason) t.source,
  ];
  return (
    items: noSourceFirst(items, (i) => i.reason),
    targets: leftFor(null),
    spares: leftFor(MoveReason.cut),
  );
}

/// More entries than this share (and [minSuspect]) on uninstalled sources
/// reads as sources not listed yet, not as a library to move.
const double maxMissingShare = 0.5;

/// See [maxMissingShare].
const int minSuspect = 10;

/// How many of [items] have no installed source, when that is more than
/// [minSuspect] and [maxMissingShare] of the [total] entries; else null.
int? mostLookMissing(List<AutoItem> items, int total) {
  final n = items.where((i) => i.reason == MoveReason.notInstalled).length;
  return n > minSuspect && n > total * maxMissingShare ? n : null;
}
