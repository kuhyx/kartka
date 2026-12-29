import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:kartka/app/feature.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/core/diagnostics/diagnostics_log.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/image_headers.dart';
import 'package:kartka/platform/page_image.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_state.dart';
import 'package:kartka/source_health/eval/eval_titles.dart';
import 'package:kartka/source_health/eval/source_evaluator.dart';
import 'package:kartka/source_health/eval/source_measure.dart';
import 'package:kartka/source_health/scoring/profile_store.dart';
import 'package:kartka/sources/device_ext/device_ext_api.dart';
import 'package:kartka/sources/device_ext/device_trials.dart';
import 'package:kartka/sync/rtdb_reader.dart';
import 'package:kartka/sync/rtdb_writer.dart';

/// The weekly source check of this device; null where extensions do not run
/// in the app (the web build), so nothing there could check them.
SourceEvaluator? sourceEvaluator(
  KartkaEnv env, {
  required SourceRegistry Function() sources,
  required ScoringProfileStore scoring,
}) {
  final runtime = env.platform.extensions;
  if (runtime == null) return null;
  final http = env.platform.http;
  final gate = EvalGate(
    online: () => hasNetwork(http),
    quiet: () => env.registry.maybe<UserQuiet>(),
  );
  return SourceEvaluator(
    state: EvalState(env.platform.kv),
    gate: gate,
    measurer: () async {
      final images = PageImageLoader(
        http: http,
        blobs: env.platform.blobs,
        imageHeaders: env.registry.all<ImageHeaders>(),
        extensions: runtime,
      );
      return SourceMeasurer(
        titles: await loadEvalTitles(),
        gate: gate,
        imageWidth: (page) async => await _widthOf(await images.load(page)),
      );
    },
    trials: DeviceTrials(runtime: runtime, http: http),
    store: () async =>
        await env.registry.maybe<DeviceExtensionsApi>()?.store() ?? const [],
    installed: (id) => sources().byId(id),
    reader: () => env.registry.maybe<RtdbReader>(),
    writer: () => env.registry.maybe<RtdbWriter>(),
    profile: () async {
      await scoring.ready;
      return scoring.profile.value;
    },
    diagnostics: DiagnosticsLog.of(env.platform.diagnostics),
  );
}

/// Whether anything on the internet answers.
Future<bool> hasNetwork(KartkaHttp http) async {
  try {
    final answer = await http
        .get(Uri.parse('https://www.gstatic.com/generate_204'))
        .timeout(const Duration(seconds: 8));
    return answer.statusCode == 204;
  } on Object {
    return false;
  }
}

/// The width of the image in [bytes], read from its header.
Future<int> _widthOf(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final image = await ui.ImageDescriptor.encoded(buffer);
  final width = image.width;
  image.dispose();
  buffer.dispose();
  return width;
}
