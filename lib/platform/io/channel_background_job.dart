import 'package:flutter/services.dart';
import 'package:kartka/platform/background_job.dart';

/// [BackgroundJob] over the `kartka/background_job` channel (AppEngine.kt).
class ChannelBackgroundJob implements BackgroundJob {
  /// [flush] writes the app's unsaved changes: the process can end with the
  /// job, and no screen change saves them then.
  const new(this.flush);

  /// Writes the unsaved changes.
  final Future<void> Function() flush;

  static const _channel = MethodChannel('kartka/background_job');

  @override
  Future<void> serve({
    required Future<void> Function() work,
    required Future<void> Function() stop,
  }) {
    _channel.setMethodCallHandler((call) async {
      await (call.method == 'start' ? work() : stop());
      await flush();
    });
    return _channel.invokeMethod('ready');
  }
}
