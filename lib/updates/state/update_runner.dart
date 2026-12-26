import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:kartka/browse/state/refresh_outcome.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_gone_error.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/core/updates/check_all.dart';
import 'package:kartka/library/data/lww.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/platform/extension_runtime.dart';

/// Waits [duration] (the retry backoff; tests pass a no-op).
typedef Delay = Future<void> Function(Duration duration);

Future<void> _wait(Duration d) => Future<void>.delayed(d);

/// The error of a check skipped because its server was found unreachable.
final class _NotChecked {
  const new();
}

/// The error of a check skipped because its source is not installed.
final class _Unavailable {
  const new();
}

/// The one shared "update all" run ([LibraryUpdater]).
///
/// Checks every library manga through [check] (4 at a time, 1 per source,
/// 2 per server), publishes [progress] as checks finish, and logs each
/// failure to [diagnostics] as `updates.check` when it happens, with the
/// source id only: no manga url, URLs stripped from the message.
///
/// A network failure (`isTransientNetworkError`) is retried [retries]
/// times, waiting [backoff], then twice that, and once more after the rest.
/// When a server still cannot be reached (`isOfflineError`), it is probed
/// for the time in [outage]; then its remaining manga are not checked: one
/// `updates.offline` entry per server, counted as `notChecked`, not
/// `failed`. A site that blocks this device (`isBlockedError`) is not asked
/// for the rest of its manga after [refusals] such answers in a row, and
/// they are counted the same way. A source nothing is registered for
/// (`UnknownSourceError`) is skipped the same way, its manga counted as
/// `unavailable` and not logged (a known state). New chapters reach the
/// updates feed through `ChapterAdditionSink`, not from here: each is
/// written once.
class UpdateRunner extends ChangeNotifier implements LibraryUpdater {
  /// Creates the runner.
  new({
    required this.libraryKeys,
    required this.check,
    this.diagnostics,
    this.clock = utcNow,
    this.retries = 2,
    this.backoff = const Duration(seconds: 1),
    this.delay = _wait,
    this.hostOf = serverOf,
    this.outage = const [2, 4, 8, 15, 30, 60],
    this.refusals = 3,
    this.foreground,
    this.quiet,
  });

  /// Keys of every manga in the library, read when a run starts.
  final Future<List<MangaKey>> Function() libraryKeys;

  /// Checks one manga.
  final CheckManga check;

  /// Where failures are logged; `null` logs nothing.
  final DiagnosticsLog? diagnostics;

  /// Clock for diagnostics entries.
  final DateTime Function() clock;

  /// Retries of a check that failed on the network.
  final int retries;

  /// Wait before the first retry; doubled for each next one.
  final Duration backoff;

  /// How the backoff is waited.
  final Delay delay;

  /// The server a source's requests go to. On the phone each extension
  /// asks its own site, so one site down says nothing about the others.
  final String Function(String sourceId) hostOf;

  /// Seconds between the probes of an unreachable server before its manga
  /// are given up on. One dropped lookup skipped 662 manga (bcf6a474).
  final List<int> outage;

  /// Blocked answers in a row after which a server is left alone: MangaFire
  /// blocked the home network, for all of its 522 manga (bcf6a474).
  final int refusals;

  /// Completes once the app is on screen: Android cuts the network of an
  /// app that is not, and a check would fail for that alone.
  final Future<void> Function()? foreground;

  /// Holds each check while the user taps around: a check takes one of the
  /// 2 requests a second MangaFire serves, and an open needs both
  /// (d4a6f1c5). The tap that started the run holds nothing.
  final UserQuiet? Function()? quiet;

  Future<UpdateSummary>? _run;
  UpdateProgress? _progress;

  @override
  UpdateProgress? get progress => _progress;

  @override
  Future<UpdateSummary> updateAll() => _run ??= _runOnce();

  Future<UpdateSummary> _runOnce() async {
    final run = _Run(quiet?.call()?.now());
    try {
      final keys = await libraryKeys();
      _publish(keys.isEmpty ? null : UpdateProgress(0, keys.length));
      var done = 0;
      void settle(UpdateResult result) {
        _publish(UpdateProgress(++done, keys.length));
        if (result is UpdateFailed && !_isSkip(result.error)) {
          run.logs.add(_log('updates.check', result.error, result, null));
        }
      }

      final first = await checkAll(
        keys,
        (key) => _guarded(key, run, retries),
        hostOf: hostOf,
        onResult: (r, _) => _isPassing(r) ? null : settle(r),
      );
      // A site that hung may answer now: one more try each.
      final hung = first.where(_isPassing).map((r) => r.key).toList();
      final again = await checkAll(
        hung,
        (key) => _guarded(key, run, 0),
        hostOf: hostOf,
        onResult: (r, _) => settle(r),
      );
      return await _summarise([...first.whereNot(_isPassing), ...again], run);
    } finally {
      _run = null;
      _publish(null);
    }
  }

  /// [check] with retries; a key of a server already found down is not
  /// checked, and one that finds it down marks it.
  Future<UpdateResult> _guarded(MangaKey key, _Run run, int retries) async {
    final sourceId = splitMangaKey(key).$1;
    final host = hostOf(sourceId);
    for (var attempt = 0; ; attempt++) {
      await foreground?.call();
      await quiet?.call()?.turn(sourceId, since: run.started);
      if (run.down.contains(host)) {
        return UpdateFailed(key, const _NotChecked());
      }
      if (run.missing.contains(sourceId)) {
        return UpdateFailed(key, const _Unavailable());
      }
      // Behind a tapped chapter's calls: sent as shown ones, the run's
      // MangaFire chapter lists filled the extension's limiter and an open
      // waited on its page list (4737fcec, 971debc8). Kept: leaving the
      // reader must not fail a check.
      final result = await runAsAhead(() => check(key), cancellable: false);
      if (result is UpdateFailed && result.error is UnknownSourceError) {
        run.missing.add(sourceId);
        return UpdateFailed(key, const _Unavailable());
      }
      if (result is UpdateFailed && isBlockedError(result.error)) {
        final count = run.blocks[host] = (run.blocks[host] ?? 0) + 1;
        run.why[host] ??= result.error;
        if (count >= refusals) run.down.add(host);
        return UpdateFailed(key, const _NotChecked());
      }
      run.blocks.remove(host);
      if (result is! UpdateFailed || !isTransientNetworkError(result.error)) {
        return result;
      }
      if (attempt >= retries) {
        if (!isOfflineError(result.error)) return result;
        final probe = attempt - retries;
        if (probe < outage.length) {
          await delay(Duration(seconds: outage[probe]));
          continue;
        }
        run.why[host] ??= result.error;
        run.down.add(host);
        return UpdateFailed(key, const _NotChecked());
      }
      await delay(backoff * (1 << attempt));
    }
  }

  Future<void> _log(
    String kind,
    Object error,
    UpdateResult? result,
    String? sourceId,
  ) async => await diagnostics?.append(
    DiagnosticEntry.failure(
      at: clock(),
      kind: kind,
      error: stripUrls('$error'),
      stack: result is UpdateFailed ? result.stack : null,
      sourceId: sourceId ?? splitMangaKey(result!.key).$1,
    ),
  );

  static bool _isSkip(Object error) =>
      error is _NotChecked || error is _Unavailable || error is MangaGoneError;

  static bool _isPassing(UpdateResult r) =>
      r is UpdateFailed && isTransientNetworkError(r.error);

  void _publish(UpdateProgress? p) {
    if (p == _progress) return;
    _progress = p;
    notifyListeners();
  }

  Future<UpdateSummary> _summarise(List<UpdateResult> results, _Run run) async {
    var chapters = 0;
    var manga = 0;
    var failed = 0;
    var unavailable = 0;
    final skipped = <String, int>{};
    for (final r in results) {
      switch (r) {
        case UpdateFound(:final added):
          chapters += added.length;
          if (added.isNotEmpty) manga++;
        case UpdateFailed(error: _NotChecked()):
          final host = hostOf(splitMangaKey(r.key).$1);
          skipped[host] = (skipped[host] ?? 0) + 1;
        case UpdateFailed(error: _Unavailable()):
          unavailable++;
        case UpdateFailed():
          failed++;
      }
    }
    for (final MapEntry(key: host, value: error) in run.why.entries) {
      final n = skipped[host] ?? 0;
      run.logs.add(
        _log('updates.offline', '$error · $n not checked', null, host),
      );
    }
    await Future.wait(run.logs);
    return UpdateSummary(
      newChapters: chapters,
      manga: manga,
      failed: failed,
      notChecked: skipped.values.fold(0, (a, b) => a + b),
      unavailable: unavailable,
      blockedBy: run.why.values.map(blockingSite).nonNulls.toList(),
    );
  }
}

/// What one run shares between its checks.
class _Run {
  new(this.started);

  /// When the run began; null without a [UpdateRunner.quiet].
  final DateTime? started;

  /// Servers found unreachable, or blocking this device.
  final down = <String>{};

  /// The first error of each server with manga not checked for it.
  final why = <String, Object>{};

  /// Blocked answers in a row, by server.
  final blocks = <String, int>{};

  /// Source ids found not installed.
  final missing = <String>{};

  /// Diagnostics writes in flight, awaited before the summary.
  final logs = <Future<void>>[];
}
