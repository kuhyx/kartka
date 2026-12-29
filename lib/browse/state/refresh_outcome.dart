import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/state/source_wait.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/core/source/manga_gone_error.dart';
import 'package:kartka/core/source/unknown_source_error.dart';

export 'package:kartka/core/redact.dart' show stripUrls;

/// What a manga-detail refresh (pull-to-refresh or the app-bar action) did.
sealed class RefreshOutcome {
  const new();
}

/// The refresh failed with [error]; the screen keeps what it showed.
final class RefreshFailed extends RefreshOutcome {
  /// Creates the outcome for [error].
  const new(this.error);

  /// The failure.
  final Object error;
}

/// The refresh worked; [added] are the chapters not listed before it,
/// oldest first.
final class RefreshSucceeded extends RefreshOutcome {
  /// Creates the outcome listing [added].
  const new(this.added);

  /// Chapters new since the previous list.
  final List<ChapterInfo> added;
}

/// Most chapter numbers a refresh snackbar lists before "+N more".
const int refreshListedChapters = 5;

/// Whether [error] only says the source is not there (not installed, or
/// not listed yet), or no longer has the manga: a known state the screen
/// shows, never a report.
bool isMissingSource(Object error) =>
    error is UnknownSourceError ||
    error is SourceUnavailable ||
    error is MangaGoneError;

/// The site that refuses the app's requests, when that is all [error]
/// says: a state the screen names (Migrate helps, Retry rarely), not a
/// failure of the app. Null for any other error.
String? refusingSite(Object error) => blockingSite(error);

/// How a refusal by [site] is spoken.
String refusalMessage(String site) => '$site refuses Kartka';

/// Logs a detail-screen [failure] as [kind] (source id only, URLs
/// stripped); a missing source ([isMissingSource]) is shown, not logged.
Future<void> logDetailFailure(
  BrowseDeps deps,
  String sourceId,
  String kind,
  Object failure, [
  StackTrace? stack,
]) async {
  if (isMissingSource(failure)) return;
  await deps.diagnostics?.append(
    DiagnosticEntry.failure(
      at: deps.clock(),
      kind: kind,
      error: stripUrls('$failure'),
      stack: stack == null ? null : StackTrace.fromString(stripUrls('$stack')),
      sourceId: sourceId,
    ),
  );
}

/// The snackbar text for [outcome]: `Refresh failed: <message>` (URL
/// secrets redacted), `No new chapters`, or `3 new: ch 101, 102, 103`
/// (at most [refreshListedChapters] numbers, then ` +N more`). A missing
/// source reads `Source <id> is not installed` / `... is not available`,
/// and a refusing site `atsu.moe refuses Kartka`, both worded so the
/// snackbar is not reported as an error.
String refreshMessage(RefreshOutcome outcome) => switch (outcome) {
  RefreshFailed(error: final UnknownSourceError e) =>
    'Source ${e.sourceId} is not installed',
  RefreshFailed(error: final SourceUnavailable e) => '$e',
  RefreshFailed(:final error) => switch (refusingSite(error)) {
    final site? => refusalMessage(site),
    null => 'Refresh failed: ${redactUrlQueries('$error')}',
  },
  RefreshSucceeded(added: []) => 'No new chapters',
  RefreshSucceeded(:final added) => _newChapters(added),
};

String _newChapters(List<ChapterInfo> added) {
  final listed = added.take(refreshListedChapters).map(_label).join(', ');
  final more = added.length - refreshListedChapters;
  return '${added.length} new: ch $listed${more > 0 ? ' +$more more' : ''}';
}

/// The word-free painted form of [added]: at most [refreshListedChapters]
/// chapter numbers, then `+N` for the rest (`101, 102 +3`).
String newChapterNumbers(List<ChapterInfo> added) {
  final listed = added.take(refreshListedChapters).map(_label).join(', ');
  final more = added.length - refreshListedChapters;
  return more > 0 ? '$listed +$more' : listed;
}

String _label(ChapterInfo c) => switch (c.number) {
  null => c.name,
  final n when n == n.truncateToDouble() => '${n.toInt()}',
  final n => '$n',
};
