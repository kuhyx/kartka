import 'dart:io';

import 'package:kartka_desktop/src/translate_route.dart';
import 'package:test/test.dart';

/// A mangatl that is off until [run], and answers [status] to a page.
class _Translator {
  new(this.port);

  final int port;
  int status = 200;
  final List<List<int>> pages = [];
  HttpServer? _server;

  Future<bool> run() async {
    final server = _server = await HttpServer.bind('127.0.0.1', port);
    server.listen((r) async {
      final body = [await for (final part in r) ...part];
      if (r.uri.path == '/api/letter') {
        pages.add(body);
        r.response
          ..statusCode = status
          ..headers.contentType = ContentType('image', 'webp')
          ..add([9, 9]);
      }
      await r.response.close();
    });
    return true;
  }

  Future<void> stop() async => _server?.close(force: true);
}

Future<int> _freePort() async {
  final s = await ServerSocket.bind('127.0.0.1', 0);
  final port = s.port;
  await s.close();
  return port;
}

void main() {
  late _Translator mangatl;
  late HttpServer server;
  late TranslateRoute route;
  final client = HttpClient();

  Future<void> serve({Future<bool> Function()? start}) async {
    mangatl = _Translator(await _freePort());
    route = TranslateRoute(
      base: Uri.parse('http://127.0.0.1:${mangatl.port}'),
      start: start ?? () => mangatl.run(),
      startLimit: const Duration(seconds: 2),
    );
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      await route.handle(r);
      await r.response.close();
    });
  }

  tearDown(() async {
    route.close();
    await server.close(force: true);
    await mangatl.stop();
  });

  Future<(int, String?, List<int>)> send(String method) async {
    final r = await client.open(method, '127.0.0.1', server.port, '/translate');
    if (method == 'POST') r.add([1, 2, 3]);
    final a = await r.close();
    final body = [await for (final part in a) ...part];
    return (a.statusCode, a.headers.contentType?.mimeType, body);
  }

  test('starts the translator once and hands the page through', () async {
    var starts = 0;
    await serve(
      start: () {
        starts++;
        return mangatl.run();
      },
    );
    for (var i = 0; i < 2; i++) {
      final (status, type, body) = await send('POST');
      expect((status, type), (200, 'image/webp'));
      expect(body, [9, 9]);
    }
    expect(starts, 1);
    expect(mangatl.pages, [
      [1, 2, 3],
      [1, 2, 3],
    ]);
  });

  test('its refusal goes on as it is', () async {
    await serve();
    mangatl.status = 422;
    expect((await send('POST')).$1, 422);
  });

  test('503 when it cannot start, 405 for anything but POST', () async {
    await serve(start: () async => false);
    expect((await send('POST')).$1, 503);
    expect((await send('GET')).$1, 405);
  });
}
