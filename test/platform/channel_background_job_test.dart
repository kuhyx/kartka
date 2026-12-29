import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/io/channel_background_job.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kartka/background_job');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('tells Android it is ready and saves after each call', () async {
    final log = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      log.add(call.method);
      return null;
    });
    await ChannelBackgroundJob(() async => log.add('flush')).serve(
      work: () async => log.add('work'),
      stop: () async => log.add('stop'),
    );
    for (final method in ['start', 'stop']) {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );
    }
    expect(log, ['ready', 'work', 'flush', 'stop', 'flush']);
  });
}
