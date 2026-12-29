import 'package:kartka/core/diagnostics/diagnostic_entry.dart';
import 'package:kartka/core/net/network_errors.dart';

/// Kinds that record what the app did, not a fault: they stay on the
/// device (`library.autoshelve`: how many entries auto-shelving moved;
/// `library.dedupe`: how many duplicates were merged; `library.backfill`: a
/// chapter list fetch for auto-shelving that failed; `migration.auto`: each
/// automatic move and a run's counts, while an entry it could not move,
/// `migration.autofail`, goes up).
const Set<String> deviceOnlyKinds = {
  'library.autoshelve',
  'library.dedupe',
  'library.backfill',
  'migration.auto',
};

/// Kind of the extension auto-update's summary line
/// (`lib/source_health/install/extension_autoupdate.dart`).
const String autoUpdateKind = 'sources.autoupdate';

/// Kind of the source check's line (`lib/source_health/eval/`).
const String sourceEvalKind = 'sources.check';

/// The word an auto-update or source check line carries when it failed.
const String autoUpdateFailed = 'failed';

/// Kinds that go up only when they say so ([autoUpdateFailed]).
const Set<String> _summaryKinds = {autoUpdateKind, sourceEvalKind};

/// Whether [e] goes up to `/kartka/errors` (`ErrorUploader`): failures and
/// slow waits do; the rest of `perf.*` (jank), [deviceOnlyKinds],
/// environment states (`isEnvironmentError`: offline, server down) a screen
/// caught, and an auto-update or source check line where nothing failed stay on
/// the device. An escaped (`uncaught.*`) one is a bug, so it goes up.
///
/// Pure Dart, so `tools/agent/uploadable.dart` judges a device log by the
/// very rule the app ships.
bool isUploadedEntry(DiagnosticEntry e) =>
    e.kind == 'perf.slow' ||
    !e.kind.startsWith('perf.') &&
        !deviceOnlyKinds.contains(e.kind) &&
        !(_summaryKinds.contains(e.kind) &&
            !e.error.contains(autoUpdateFailed)) &&
        (e.kind.startsWith('uncaught.') || !isEnvironmentError(e.error));
