/// The library as the account's sync database holds it, changed without any
/// running app: every device takes the change over at its next poll. Used by
/// `tools/library/kartka_library.dart`.
library;

import 'package:crdt_sync/crdt_sync.dart' show Hlc;
import 'package:fuzzy_search/fuzzy_search.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/sync/merge/merge_rules.dart';
import 'package:kartka/sync/rtdb_transport.dart';
import 'package:kartka/sync/sync_feed.dart';
import 'package:kartka/sync/sync_namespaces.dart';
import 'package:kartka/sync/wire/wire.dart';

/// Why a request was refused; nothing was written.
class RemoteLibraryException implements Exception {
  /// Creates a refusal with a [message] for the caller to print.
  const new(this.message);

  /// What was wrong.
  final String message;

  @override
  String toString() => message;
}

/// Lists, removes and restores entries straight in the sync database.
class RemoteLibrary {
  /// Works on [transport] as the peer [deviceId] (one RTDB-safe key).
  new(this.transport, {required this.deviceId, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// The account's `/kartka` tree.
  final RtdbTransport transport;

  /// This peer's name in `revs/`, `log/` and the clocks it writes.
  final String deviceId;

  final DateTime Function() _now;

  /// Every entry by title; the removed ones only with [removed].
  Future<List<LibraryEntry>> entries({bool removed = false}) async => [
    for (final n in (await _nodes()).values)
      if (libraryFromNode(n) case final e? when e.removed == removed) e,
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  /// The one entry each of [wanted] names, by its key or a part of its title.
  /// Throws when one names none or several, so a slip changes nothing.
  Future<List<LibraryEntry>> find(
    List<String> wanted, {
    bool removed = false,
  }) async {
    final all = await entries(removed: removed);
    return {for (final w in wanted) _one(all, w)}.toList();
  }

  /// Marks [entries] removed, or back in the library when not [removed], in
  /// one atomic write that is announced to the other devices.
  Future<void> setRemoved(
    List<LibraryEntry> entries, {
    required bool removed,
  }) async {
    final nodes = <String, Node>{};
    for (final e in entries) {
      final path = libraryPath(e.key);
      final old = fromRtdb(await transport.get(path));
      if (old is! Node) throw RemoteLibraryException('gone: ${e.title}');
      final last = newestClock(old, null);
      final tick = Hlc.newTick(
        deviceId,
        previous: last == null ? null : Hlc.fromStr(last),
        wallTimeMsOverride: _now().toUtc().millisecondsSinceEpoch,
      );
      final delta = stampChanges(old, {'removed': removed}, tick.toStr());
      if (delta != null) nodes[path] = mergeLwwNode(old, delta);
    }
    if (nodes.isEmpty) return;
    // The counter lives in the database, so this peer needs no state here.
    final rev = int.tryParse('${await transport.get('revs/$deviceId')}') ?? 0;
    final paths = nodes.keys.toList()..sort();
    await transport.patch({...nodes, ...feedUpdates(deviceId, rev + 1, paths)});
  }

  Future<Map<String, Node>> _nodes() async => flattenNodes(
    'library',
    await transport.get('library'),
    kSyncNamespaces['library']!.$1,
  );

  LibraryEntry _one(List<LibraryEntry> all, String wanted) {
    final low = wanted.toLowerCase();
    final exact = all.where(
      (e) => e.key == wanted || e.title.toLowerCase() == low,
    );
    final hits = exact.isNotEmpty
        ? exact.toList()
        : [
            for (final e in all)
              if (e.title.toLowerCase().contains(low)) e,
          ];
    if (hits.length == 1) return hits.single;
    // Never picked by itself: the caller changes or deletes the entry.
    final close = fuzzySearch(
      wanted,
      all,
      (e) => [e.title],
    ).take(3).map((e) => '; close: ${e.title} [${e.key}]').join();
    final some = hits.take(5).map((e) => '${e.title} [${e.key}]').join('; ');
    throw RemoteLibraryException(
      hits.isEmpty
          ? 'no entry matches "$wanted"$close'
          : '"$wanted" matches ${hits.length} entries: $some',
    );
  }
}
