import 'package:kartka/source_health/model/json_read.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

/// What checking one source gave: its record without a judgement, and what
/// the judgement needs besides. Kept on the phone until the run publishes,
/// so an interrupted run goes on where it stopped.
class SourceSample {
  /// Creates a sample.
  const new({required this.record, this.found = const {}, this.answered});

  /// Reads [toJson]; null when [json] is no sample.
  static SourceSample? fromJson(Object? json) {
    final m = asMap(json);
    final record = SourceHealthRecord.fromJson(m?['record']);
    if (m == null || record == null) return null;
    return SourceSample(
      record: record,
      found: {...readStrings(m, 'found')},
      answered: readDouble(m, 'answered'),
    );
  }

  /// The metrics.
  final SourceHealthRecord record;

  /// Keys of the titles the source has.
  final Set<String> found;

  /// Share of its requests the source answered; null when its extension did
  /// not even load, which says nothing about the site.
  final double? answered;

  /// The JSON kept on the phone.
  Map<String, Object?> toJson() => compact({
    'record': record.toJson(),
    'found': [...found],
    'answered': answered,
  });
}
