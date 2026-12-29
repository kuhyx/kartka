import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/sources/device_ext/device_trials.dart';

import '../../source_health/eval/eval_fakes.dart';

void main() {
  final entry = storeEntry('pkg.a', const {'1': 'en'});

  test('a trial downloads the APK, lists its sources and ends', () async {
    final runtime = FakeExtensionRuntime(
      handler: (m, _) => m == 'trial'
          ? {
              'pkg': 'pkg.a',
              'sources': [
                {'id': '1', 'name': 'A', 'lang': 'en', 'supportsLatest': true},
              ],
            }
          : true,
    );
    final trials = DeviceTrials(
      runtime: runtime,
      http: FakeKartkaHttp(
        (r) => KartkaResponse(
          statusCode: '${r.url}' == entry.apkUrl ? 200 : 404,
          bodyBytes: Uint8List.fromList([1, 2]),
        ),
      ),
    );
    final [source] = await trials.start(entry);
    expect(source.ref.id, 'suwayomi:1');
    await trials.end(entry.pkg);
    expect([for (final (m, _) in runtime.calls) m], ['trial', 'endTrial']);
    expect(runtime.calls.first.$2['apk'], [1, 2]);
    expect(runtime.calls.last.$2, {'pkg': 'pkg.a'});
  });

  test('a store that does not answer is an error', () async {
    final trials = DeviceTrials(
      runtime: FakeExtensionRuntime(),
      http: FakeKartkaHttp((_) => FakeKartkaHttp.text('', status: 503)),
    );
    await expectLater(trials.start(entry), throwsA(isA<KartkaHttpException>()));
  });
}
