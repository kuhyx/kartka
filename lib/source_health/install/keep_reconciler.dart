import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kartka/core/diagnostics/diagnostic_entry.dart';
import 'package:kartka/core/diagnostics/diagnostics_log.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/source_health/feed/source_health_feed.dart';
import 'package:kartka/source_health/install/auto_install_state.dart';
import 'package:kartka/source_health/install/install_ports.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/install/rejected_pruner.dart';
import 'package:kartka/source_health/install/source_installs.dart';
import 'package:kartka/source_health/install/source_probe.dart';
import 'package:kartka/source_health/install/uninstall_marks.dart';
import 'package:kartka/source_health/install/unlisted_sources.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

/// Installs the missing [installTargets] (every `keep` source, every one a
/// library entry uses, and the [standInsOf] them) without asking, once per
/// published evaluation, when the library starts using a source, and at a
/// start that finds a sole home gone ([missesSoleHome]), then tests each. The
/// store names the package of one without a record ([unlistedSources]).
///
/// Uninstalls only extensions whose sources were all rejected for good and
/// are unused ([pruneRejected]). `pkg` installs on the Suwayomi side (one
/// install per package), else `plugin` through the plugin manager.
/// An unreadable side is skipped and the publish not remembered: the next
/// start retries. Failures are flagged ([flagOf]) and logged.
class KeepReconciler extends ChangeNotifier {
  /// Creates the reconciler; it does nothing until [start] or [reconcile].
  new({
    required this.kv,
    required this.probe,
    SuwayomiExtensionInstaller? Function()? suwayomi,
    PluginRepoInstaller? Function()? plugins,
    this.diagnostics,
    this.now = DateTime.now,
    this.concurrency = 2,
    this._librarySources,
  }) : _suwayomi = suwayomi ?? _none,
       _plugins = plugins ?? _none;

  static T? _none<T>() => null;

  /// Device-local storage of [state].
  final KeyValueStore kv;

  /// Tests a freshly installed source.
  final SourceProbe probe;

  /// Where failures are logged.
  final DiagnosticsLog? diagnostics;

  /// Current time, for the log.
  final DateTime Function() now;

  /// Installs in flight at most.
  final int concurrency;

  final SuwayomiExtensionInstaller? Function() _suwayomi;
  final PluginRepoInstaller? Function() _plugins;
  final Stream<Set<String>> Function()? _librarySources;
  Set<String>? _library;
  final _subs = <StreamSubscription<Object?>>[];
  List<SourceHealthRecord>? _records;
  SourceHealthMeta? _meta;
  var _metaSeen = false;
  Future<void>? _running;
  var _again = false;
  var _homesChecked = false;

  /// What the last run did (empty before [load]).
  AutoInstallState state = const AutoInstallState();

  /// The quiet one-line status of the last run; null when nothing to say.
  String? get status => state.status;

  /// The flag shown for source [id] after a failed install or test.
  String? flagOf(String id) => state.failures[id]?.flag;

  /// Whether publish [id] with library sources [library] needs a run: a
  /// new publish or [installPlan], or a library source not seen last time.
  bool needsRun(String id, [Set<String> library = const {}]) =>
      id != state.publishId ||
      state.plan != installPlan ||
      !state.librarySources.toSet().containsAll(library);

  /// Reads the stored state.
  Future<void> load() async {
    state = await AutoInstallState.load(kv);
    notifyListeners();
  }

  /// Loads the state, then reconciles every new publish of [feed].
  Future<void> start(SourceHealthFeed feed) async {
    await load();
    _subs
      ..add(
        feed.watch().listen((r) {
          _records = r;
          _kick();
        }, onError: (Object _) {}),
      )
      ..add(
        feed.watchMeta().listen(
          _sawMeta,
          onError: (Object _) => _sawMeta(null),
        ),
      );
    final library = _librarySources?.call();
    if (library == null) {
      _library = const {};
    } else {
      _subs.add(
        library.listen((ids) {
          _library = ids;
          _kick();
        }, onError: (Object _) {}),
      );
    }
  }

  void _sawMeta(SourceHealthMeta? meta) {
    _meta = meta;
    _metaSeen = true;
    _kick();
  }

  void _kick() {
    final records = _records;
    final library = _library;
    if (records == null || !_metaSeen || library == null) return;
    final id = publishIdOf(records, _meta);
    if (id == null) return;
    final checkHomes = !_homesChecked && soleHomeOf(library).isNotEmpty;
    if (!checkHomes && !needsRun(id, library)) return;
    if (_running != null) {
      _again = true;
      return;
    }
    if (checkHomes) _homesChecked = true;
    _running = reconcile(records, id, library: library).whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        _kick();
      }
    });
  }

  /// Installs and tests the [installTargets] of [records] and [library]
  /// that are missing, re-tests the ones flagged last time, and remembers
  /// [publishId] and [library] when both sides could be read, then removes
  /// [rejected] (default: the meta's) extensions ([pruneRejected]). A
  /// publish already reconciled is a no-op, unless a sole home is gone.
  Future<void> reconcile(
    List<SourceHealthRecord> records,
    String publishId, {
    Set<String> library = const {},
    Set<String>? rejected,
  }) async {
    final seen = !needsRun(publishId, library);
    if (seen && soleHomeOf(library).isEmpty) return;
    final gone = rejected ?? _meta?.rejectedIds ?? const {};
    final (suwayomi, plugins) = (_suwayomi(), _plugins());
    final (packages, pluginIds) = await installedOn(suwayomi, plugins);
    final unlisted = await unlistedSources(suwayomi, records, library);
    final all = [...records, ...?unlisted];
    final keep = installTargets(all, library, rejected: gone);
    if (seen && !missesSoleHome(keep, library, packages)) return;
    final jobs = planKeepInstalls(
      keep,
      packages: packages,
      plugins: pluginIds,
      skipped: await UninstallMarks(kv).load(),
      soleHome: soleHomeOf(library),
    );
    final installed = <String>[];
    final failures = <String, AutoInstallFailure>{};
    void fail(String id, AutoInstallStage stage, String reason) {
      final redacted = stripUrls(reason);
      failures[id] = AutoInstallFailure(stage, redacted);
      unawaited(
        diagnostics?.append(
          DiagnosticEntry.failure(
            at: now(),
            kind: 'sources.autoinstall',
            error: '${stage.name} failed: $redacted',
            sourceId: id,
          ),
        ),
      );
    }

    Future<void> test(String id) async {
      if (await probe(id) case final why?) {
        fail(id, AutoInstallStage.test, why);
      }
    }

    await runPooled(jobs, concurrency, (group) async {
      final first = group.first;
      try {
        if (first.pkg case final pkg?) {
          await suwayomi!.installExtension(pkg);
        } else {
          final ref = first.plugin!;
          await plugins!.installPlugin(repo: ref.repo, id: ref.id);
        }
      } on Object catch (e) {
        for (final r in group) {
          fail(r.id, AutoInstallStage.install, '$e');
        }
        return;
      }
      for (final r in group) {
        installed.add(r.id);
        await test(r.id);
      }
    });
    final queued = {for (final g in jobs) ...g.map((r) => r.id)};
    for (final MapEntry(key: id, value: was) in state.failures.entries) {
      if (was.stage != AutoInstallStage.test || queued.contains(id)) continue;
      if (keep.any((r) => r.id == id)) await test(id);
    }
    final complete =
        unlisted != null &&
        (suwayomi == null || packages != null) &&
        (plugins == null || pluginIds != null);
    state = state.ran(
      complete ? publishId : null,
      plan: installPlan,
      library: library,
      installed: installed,
      failures: failures,
    );
    await state.save(kv);
    notifyListeners();
    await pruneRejected(suwayomi, rejected: gone, library: library);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}
