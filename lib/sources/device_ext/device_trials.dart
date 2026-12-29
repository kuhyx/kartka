import 'dart:typed_data';

import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/sources/device_ext/device_ext_api.dart';
import 'package:kartka/sources/device_ext/device_ext_source.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';

/// Loads store extensions for a moment without installing them: they are
/// in no list, and nothing of them is left after [end] (the source check).
class DeviceTrials {
  /// Creates the port over [runtime]; APKs download through [http].
  const new({required this.runtime, required this.http});

  /// The Kotlin host.
  final ExtensionRuntime runtime;

  /// Downloads the APKs.
  final KartkaHttp http;

  /// Downloads and loads [entry]; its sources work until [end].
  Future<List<DeviceExtSource>> start(RepoExtension entry) async {
    final url = Uri.parse(entry.apkUrl);
    final res = await http.get(url);
    if (!res.ok) throw KartkaHttpException(url, res.statusCode);
    final ext =
        (await runtime.invoke('trial', {
              'apk': Uint8List.fromList(res.bodyBytes),
            }))!
            as Map<Object?, Object?>;
    return [
      for (final s in ext['sources']! as List<Object?>)
        DeviceExtSource(
          info: DeviceSourceInfo.fromMap(s! as Map<Object?, Object?>),
          runtime: runtime,
        ),
    ];
  }

  /// Drops the extension [pkg] again.
  Future<void> end(String pkg) => runtime.invoke('endTrial', {'pkg': pkg});
}
