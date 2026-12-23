import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/install/keep_reconciler.dart';
import 'package:kartka/source_health/install/uninstall_marks.dart';
import 'package:kartka/source_health/model/source_health_meta.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

import '../ui/harness.dart';
import 'autoinstall_fakes.dart';

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('a new published run triggers a reconcile keyed by its runId; the '
      'same run again does nothing', () async {
    final rig = ReconcileRig();
    final feed = ControlledFeed();
    var notified = 0;
    rig.reconciler.addListener(() => notified++);
    await rig.reconciler.start(feed);
    final records = [keepRecord('suwayomi:1', pkg: 'pkg.a')];
    feed.controller.add(records);
    await settle();
    expect(rig.suwayomi.calls, isEmpty, reason: 'waits for the meta');
    feed.meta.add(const SourceHealthMeta(runId: '2026-W44'));
    await settle();
    expect(rig.suwayomi.calls, ['list', 'install:pkg.a']);
    expect(rig.reconciler.state.publishId, '2026-W44');
    expect(notified, greaterThan(0));
    feed.controller.add(records);
    await settle();
    expect(rig.suwayomi.calls, hasLength(2));
    // Next week's run reconciles again (nothing missing now: only lists).
    feed.meta.add(const SourceHealthMeta(runId: '2026-W45'));
    await settle();
    expect(rig.suwayomi.calls, ['list', 'install:pkg.a', 'list']);
    rig.reconciler.dispose();
  });

  test('a run without meta is keyed by its newest probe time', () async {
    final rig = ReconcileRig();
    final feed = ControlledFeed();
    await rig.reconciler.start(feed);
    feed.meta.add(null);
    feed.controller.add([
      SourceHealthRecord(
        id: 'suwayomi:1',
        name: 'One',
        pkg: 'pkg.a',
        verdict: keepRecord('x').verdict,
        probedAt: DateTime.utc(2026, 10, 25, 12),
      ),
    ]);
    await settle();
    expect(rig.reconciler.state.publishId, '2026-10-25T12:00:00.000Z');
    rig.reconciler.dispose();
  });

  test('records judged by a profiled run wait for their meta, so a start '
      'never re-runs a reconciled publish', () async {
    final rig = ReconcileRig();
    await rig.reconciler.reconcile([keepRecord('x')], '2026-W44');
    final again = ReconcileRig(suwayomi: rig.suwayomi, kv: rig.kv);
    final feed = ControlledFeed();
    await again.reconciler.start(feed);
    final published = SourceHealthRecord(
      id: 'suwayomi:1',
      name: 'One',
      pkg: 'pkg.a',
      verdict: keepRecord('x').verdict,
      probedAt: DateTime.utc(2026, 10, 25, 12),
      defaultScore: 0.95,
    );
    // The meta poll has not answered yet.
    feed.meta.add(null);
    feed.controller.add([published]);
    await settle();
    expect(rig.suwayomi.calls, ['list']);
    feed.meta.add(const SourceHealthMeta(runId: '2026-W44'));
    await settle();
    expect(rig.suwayomi.calls, ['list'], reason: 'W44 is reconciled already');
    again.reconciler.dispose();
  });

  test('a sole home that was removed since is installed again at the next '
      'start, though the publish and the library are the same', () async {
    final records = [
      keepRecord('suwayomi:1', pkg: 'pkg.a', verdict: HealthVerdict.cut),
    ];
    const library = {'suwayomi:1', '${soleHomeMark}suwayomi:1'};
    final kv = MemoryKeyValueStore();
    await UninstallMarks(kv).mark('pkg.a');
    final suwayomi = FakeSuwayomi();
    Future<ReconcileRig> open() async {
      final rig = ReconcileRig(suwayomi: suwayomi, kv: kv, withLibrary: true);
      final feed = ControlledFeed();
      await rig.reconciler.start(feed);
      feed.controller.add(records);
      feed.meta.add(const SourceHealthMeta(runId: 'W44'));
      rig.library.add(library);
      await settle();
      return rig;
    }

    (await open()).reconciler.dispose();
    expect(suwayomi.calls, ['list', 'install:pkg.a']);
    // Still there: the next start only looks.
    (await open()).reconciler.dispose();
    expect(suwayomi.calls, ['list', 'install:pkg.a', 'list']);
    suwayomi
      ..installed.clear()
      ..calls.clear();
    final rig = await open();
    expect(suwayomi.calls, ['list', 'install:pkg.a']);
    // One look per start: a removal by hand is not undone under the user.
    suwayomi.installed.clear();
    rig.library.add(library);
    await settle();
    expect(suwayomi.calls, ['list', 'install:pkg.a']);
    rig.reconciler.dispose();
  });

  test('nothing to key by (no meta, no probe times) means no run', () async {
    final rig = ReconcileRig();
    final feed = ControlledFeed();
    await rig.reconciler.start(feed);
    feed.meta.addError(StateError('meta unreadable'));
    feed.controller
      ..addError(StateError('read failed'))
      ..add([keepRecord('suwayomi:1', pkg: 'pkg.a')]);
    await settle();
    expect(rig.suwayomi.calls, isEmpty);
    rig.reconciler.dispose();
  });

  test('a publish arriving mid-run is reconciled right after', () async {
    final rig = ReconcileRig();
    final gate = Completer<String?>();
    final slow = KeepReconciler(
      kv: rig.kv,
      probe: (_) => gate.future,
      suwayomi: () => rig.suwayomi,
    );
    final feed = ControlledFeed();
    await slow.start(feed);
    feed.controller.add([keepRecord('suwayomi:1', pkg: 'pkg.a')]);
    feed.meta.add(const SourceHealthMeta(runId: 'W1'));
    await settle();
    feed.controller.add([
      keepRecord('suwayomi:1', pkg: 'pkg.a'),
      keepRecord('suwayomi:2', pkg: 'pkg.b'),
    ]);
    feed.meta.add(const SourceHealthMeta(runId: 'W2'));
    await settle();
    expect(rig.suwayomi.calls, ['list', 'install:pkg.a']);
    gate.complete(null);
    await settle();
    expect(rig.suwayomi.calls, [
      'list',
      'install:pkg.a',
      'list',
      'install:pkg.b',
    ]);
    expect(slow.state.publishId, 'W2');
    slow.dispose();
  });
}
