import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/fullscreen.dart';
import 'package:kartka/reader/platform/reader_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  test('keeps the screen awake only on Android', () async {
    final wake = <bool>[];
    final android = PlatformReaderSystem(
      isAndroid: true,
      isWeb: false,
      wakelock: ({required on}) async => wake.add(on),
    );
    await android.keepAwake(on: true);
    await android.keepAwake(on: false);
    expect(wake, [true, false]);

    final desktop = PlatformReaderSystem(
      isAndroid: false,
      isWeb: true,
      wakelock: ({required on}) async => wake.add(on),
    );
    await desktop.keepAwake(on: true);
    expect(wake, [true, false]);
  });

  test('Android fullscreen hides and restores the system bars', () async {
    final system = PlatformReaderSystem(
      isAndroid: true,
      isWeb: false,
      wakelock: ({required on}) async {},
    );
    await system.setFullscreen(on: true);
    await system.setFullscreen(on: false);
    final modes = [
      for (final c in calls)
        if (c.method == 'SystemChrome.setEnabledSystemUIMode') c.arguments,
    ];
    expect(modes, ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
  });

  test('a page is saved through the hook, which names the folder', () async {
    final saved = <(String, String, int)>[];
    final system = PlatformReaderSystem(
      isAndroid: true,
      isWeb: false,
      wakelock: ({required on}) async {},
      save: (name, mime, bytes) async {
        saved.add((name, mime, bytes.length));
        return 'Pictures/Kartka';
      },
    );
    expect(
      await system.saveImage('a.png', 'image/png', Uint8List(3)),
      'Pictures/Kartka',
    );
    expect(saved, [('a.png', 'image/png', 3)]);
  });

  test('a page is translated through the hook', () async {
    final system = PlatformReaderSystem(
      isAndroid: true,
      isWeb: false,
      wakelock: ({required on}) async {},
      english: (bytes) async => Uint8List(bytes.length + 1),
    );
    expect(await system.translate(Uint8List(3)), hasLength(4));
  });

  test('web fullscreen goes through the browser hook', () async {
    final requests = <bool>[];
    final system = PlatformReaderSystem(
      isAndroid: false,
      isWeb: true,
      wakelock: ({required on}) async {},
      browserFullscreen: ({required on}) async => requests.add(on),
    );
    await system.setFullscreen(on: true);
    await system.setFullscreen(on: false);
    expect(requests, [true, false]);
    expect(calls, isEmpty);
  });

  test('host() reads the running platform', () {
    final system = PlatformReaderSystem.host();
    // flutter_test reports Android as the target platform on every host.
    expect(system.isAndroid, defaultTargetPlatform == TargetPlatform.android);
    expect(system.isWeb, isFalse);
  });

  test('the non-web fullscreen hook is a no-op', () async {
    await setBrowserFullscreen(on: true);
    expect(calls, isEmpty);
    final web = PlatformReaderSystem(
      isAndroid: false,
      isWeb: true,
      wakelock: ({required on}) async {},
    );
    expect(web.isFullscreen, isFalse);
    final android = PlatformReaderSystem(
      isAndroid: true,
      isWeb: false,
      wakelock: ({required on}) async {},
    );
    expect(android.isFullscreen, isNull);
  });
}
