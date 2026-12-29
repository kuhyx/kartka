import 'package:kartka/sync/polling_rtdb_reader.dart';
import 'package:kartka/sync/rtdb_reader.dart';

/// Writes parts of `/kartka` that are not synced records: the source
/// check's results. The counterpart of [RtdbReader].
abstract interface class RtdbWriter {
  /// One atomic update: each key is a path below the root, each value
  /// replaces the node there (null deletes it). Throws when signed out.
  Future<void> patch(Map<String, Object?> updates);
}

/// An [RtdbWriter] over the sync part's transport.
class TransportRtdbWriter implements RtdbWriter {
  /// Writes via [open].
  new(this.open);

  /// Transport factory; null when signed out.
  final ReaderOpener open;

  @override
  Future<void> patch(Map<String, Object?> updates) async {
    final transport = await open();
    if (transport == null) throw StateError('Sync is not signed in.');
    await transport.patch(updates);
  }
}
