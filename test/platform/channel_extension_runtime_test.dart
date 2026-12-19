import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/io/channel_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kartka/ext');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('passes calls through and maps host errors', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'boom') {
        throw PlatformException(code: 'ext_error', message: 'site down');
      }
      if (call.method == 'bare') throw PlatformException(code: 'only_code');
      if (call.method == 'image') return Uint8List.fromList([7]);
      return {'ok': true};
    });
    const runtime = ChannelExtensionRuntime();
    expect(await runtime.invoke('installed'), {'ok': true});
    expect(
      await runtime.image('5', index: 2, url: '/p', imageUrl: 'https://i'),
      [7],
    );
    expect(calls[1].arguments, {
      'id': '5',
      'index': 2,
      'url': '/p',
      'imageUrl': 'https://i',
    });
    await expectLater(
      runtime.invoke('boom'),
      throwsA(
        isA<ExtensionRuntimeException>().having(
          (e) => '$e',
          'message',
          'site down',
        ),
      ),
    );
    await expectLater(
      runtime.invoke('bare'),
      throwsA(isA<ExtensionRuntimeException>()),
    );
  });

  test('background calls say so; a cancelled one throws its own type '
      '(64f0bd6f)', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'pages') {
        throw PlatformException(code: 'cancelled', message: 'cancelled');
      }
      return null;
    });
    const runtime = ChannelExtensionRuntime();
    await runtime.invoke('details', {'id': '1'});
    await expectLater(
      runAsBackground(() => runtime.invoke('pages', {'id': '1'})),
      throwsA(isA<ExtensionCallCancelled>()),
    );
    expect(calls.map((c) => c.arguments), [
      {'id': '1'},
      {'id': '1', 'background': true},
    ]);
    await runtime.cancelBackground();
    expect(calls.last.method, 'cancelBackground');
    await runtime.cancelAhead();
    expect(calls.last.method, 'cancelAhead');
    await runtime.touch();
    expect(calls.last.method, 'touch');
  });

  test('look-ahead calls say so and are not cancellable', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const runtime = ChannelExtensionRuntime();
    await runAsAhead(() => runtime.invoke('image', {'id': '1'}));
    await runtime.invoke('image', {'id': '1'});
    expect(calls.map((c) => c.arguments), [
      {'id': '1', 'ahead': true},
      {'id': '1'},
    ]);
  });

  test('a kept look-ahead call is marked to outlive cancelAhead', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const runtime = ChannelExtensionRuntime();
    await runAsAhead(
      () => runtime.invoke('image', {'id': '1'}),
      cancellable: false,
    );
    expect(calls.single.arguments, {'id': '1', 'ahead': true, 'keep': true});
  });

  test('a quiet call (the auto migration) goes as a kept look-ahead, never '
      'as a shown one (4737fcec, 971debc8)', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const runtime = ChannelExtensionRuntime();
    await runAsQuiet(() => runtime.invoke('search', {'id': '1'}));
    await runAsShown(() => runtime.invoke('pages', {'id': '1'}));
    expect(calls.map((c) => c.arguments), [
      {'id': '1', 'ahead': true, 'keep': true},
      {'id': '1'},
    ]);
  });

  test('image URLs round-trip through loadExtImage', () async {
    final url = extImageUrl('42', index: 3, url: '/p/3', imageUrl: 'https://x');
    final plain = extImageUrl('42', index: 0);
    expect(Uri.parse(plain).queryParameters.containsKey('img'), isFalse);
    final fake = FakeExtensionRuntime(
      images: {
        'https://x': Uint8List.fromList([1]),
      },
    );
    expect(await loadExtImage(fake, Uri.parse(url)), [1]);
    expect(fake.calls.single.$2, {'id': '42', 'index': 3, 'url': '/p/3'});
    final bare = Uri.parse('kartka-ext://source/42');
    await expectLater(
      loadExtImage(fake, bare),
      throwsA(isA<ExtensionRuntimeException>()),
    );
    expect(await fake.invoke('popular'), isNull);
    expect(await fake.invoke('init'), isA<Map<Object?, Object?>>());
  });
}
