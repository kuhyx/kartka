import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/source_health/install/auto_install_state.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/install/uninstall_marks.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

import 'autoinstall_fakes.dart';

SourceHealthRecord _cut(String id, double held) =>
    keepRecord(id, pkg: 'pkg.$id', verdict: HealthVerdict.cut, held: held);

// The live ranking (2026-12-23): MangaFire holds 522 of 713 library manga
// and blocks the home network; only it and Atsumaru are `keep`.
final List<SourceHealthRecord> _records = [
  keepRecord('fire', pkg: 'pkg.fire', held: 0.976),
  _cut('weeb', 0.892),
  _cut('xcomic', 0.968),
  _cut('mangak', 0.966),
];

void main() {
  test('the sources that hold the most titles are the stand-ins; kept, '
      'library, rejected, thin and unreachable ones are not', () {
    final records = [
      ..._records,
      _cut('library', 0.99),
      _cut('rejected', 0.99),
      _cut('thin', 0.59),
      keepRecord('no-pkg', verdict: HealthVerdict.cut, held: 0.99),
      const SourceHealthRecord(
        id: 'gone',
        name: 'gone',
        pkg: 'pkg.gone',
        unreachable: true,
      ),
      for (var i = 0; i < maxStandInInstalls; i++) _cut('more$i', 0.7),
    ];
    final ids = standInsOf(records, {'library'}, rejected: {'rejected'});
    expect(ids, hasLength(maxStandInInstalls));
    expect(ids.take(4), ['xcomic', 'mangak', 'weeb', 'more0']);
  });

  test('stand-ins are installed and tested, but not one the user '
      'uninstalled or one rejected for good', () async {
    final rig = ReconcileRig();
    await UninstallMarks(rig.kv).mark('pkg.weeb');
    await rig.reconciler.reconcile(_records, 'W1', rejected: {'mangak'});
    expect(rig.suwayomi.installed, {'pkg.fire', 'pkg.xcomic'});
    expect(rig.probed, unorderedEquals(['fire', 'xcomic']));
  });

  test('a publish reconciled before there were stand-ins runs once '
      'more', () async {
    final rig = ReconcileRig();
    await rig.kv.set(AutoInstallState.kvKey, '{"publishId":"W1"}');
    await rig.reconciler.load();
    expect(rig.reconciler.needsRun('W1'), isTrue);
    await rig.reconciler.reconcile(_records, 'W1');
    expect(rig.suwayomi.installed, hasLength(4));
    expect(rig.reconciler.needsRun('W1'), isFalse);

    final again = ReconcileRig(suwayomi: rig.suwayomi, kv: rig.kv);
    await again.reconciler.load();
    expect(again.reconciler.needsRun('W1'), isFalse);
  });
}
