import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/source_health/install/install_ports.dart';
import 'package:kartka/source_health/install/keep_plan.dart';
import 'package:kartka/source_health/install/uninstall_marks.dart';
import 'package:kartka/source_health/install/unlisted_sources.dart';

import 'autoinstall_fakes.dart';

/// A side whose store offers [offered] (source id to package).
class _Store extends FakeSuwayomi
    implements ExtensionSourceLister, ExtensionSourceFinder {
  new(this.offered);

  final Map<String, String> offered;
  final asked = <Set<String>>[];
  bool down = false;

  @override
  Future<Map<String, Set<String>>> packageSources() async => {
    for (final MapEntry(key: id, value: pkg) in offered.entries)
      if (installed.contains(pkg)) pkg: {id},
  };

  @override
  Future<Map<String, String>> packagesOf(Set<String> ids) async {
    asked.add({...ids});
    if (down) throw StateError('store down');
    return {for (final id in ids) id: ?offered[id]};
  }
}

// Live (2026-12-23): Cyanide & Happiness and AllManga were rejected for good,
// so their records are gone, and 33 library manga are still on them.
void main() {
  final records = [keepRecord('fire', pkg: 'pkg.fire')];
  _Store store() => _Store({'explosm': 'pkg.explosm', 'other': 'pkg.other'});

  test('a library source without a record is installed and tested; it is '
      'looked up only while it is missing', () async {
    final side = store();
    final rig = ReconcileRig(suwayomi: side);
    await rig.reconciler.reconcile(
      records,
      'W1',
      library: {'explosm', 'fire', 'nowhere'},
      rejected: {'explosm'},
    );
    expect(side.installed, {'pkg.fire', 'pkg.explosm'});
    expect(rig.probed, unorderedEquals(['fire', 'explosm']));
    expect(side.asked, [
      {'explosm', 'nowhere'},
    ]);
    expect(await unlistedSources(side, records, {'explosm'}), isEmpty);
    expect(side.asked, hasLength(1));
  });

  test('one the user uninstalled stays away, unless it is a sole home; that '
      'one comes back at a later start of the same publish', () async {
    final side = store();
    final rig = ReconcileRig(suwayomi: side);
    await UninstallMarks(rig.kv).mark('pkg.explosm');
    await rig.reconciler.reconcile(records, 'W1', library: {'explosm'});
    expect(side.installed, {'pkg.fire'});
    const library = {'explosm', '${soleHomeMark}explosm'};
    await rig.reconciler.reconcile(records, 'W1', library: library);
    expect(side.installed, {'pkg.fire', 'pkg.explosm'});
    side.installed.remove('pkg.explosm');
    await rig.reconciler.reconcile(records, 'W1', library: library);
    expect(side.installed, {'pkg.fire', 'pkg.explosm'});
  });

  test('a store that is down leaves the publish open for the next '
      'start', () async {
    final side = store()..down = true;
    final rig = ReconcileRig(suwayomi: side);
    await rig.reconciler.reconcile(records, 'W1', library: {'explosm'});
    expect(side.installed, {'pkg.fire'});
    expect(rig.reconciler.needsRun('W1', {'explosm'}), isTrue);
    side.down = false;
    await rig.reconciler.reconcile(records, 'W1', library: {'explosm'});
    expect(side.installed, contains('pkg.explosm'));
    expect(rig.reconciler.needsRun('W1', {'explosm'}), isFalse);
  });

  test('a side that knows no store is asked nothing', () async {
    expect(await unlistedSources(FakeSuwayomi(), records, {'x'}), isEmpty);
    expect(await unlistedSources(null, records, {'x'}), isEmpty);
  });
}
