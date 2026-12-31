import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/platform/http_kartka.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/platform/wrapper_protocol.dart';

void main() {
  group('DirectKartkaHttp', () {
    test('sends method, headers, body; forces the Kartka UA', () async {
      late http.BaseRequest seen;
      late String seenBody;
      final client = MockClient((r) async {
        seen = r;
        seenBody = r.body;
        return http.Response('ok', 201, headers: {'x-a': '1'});
      });
      final kh = DirectKartkaHttp(client);
      final r = await kh.send(
        'PATCH',
        Uri.parse('https://api.myanimelist.net/v2/x'),
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'User-Agent': 'Mozilla/5.0 spoof',
        },
        body: 'num_chapters_read=3',
      );
      expect(seen.method, 'PATCH');
      expect(seen.headers['user-agent'], kartkaUserAgent);
      expect(seen.headers['content-type'], 'application/x-www-form-urlencoded');
      expect(seenBody, 'num_chapters_read=3');
      expect(r.statusCode, 201);
      expect(r.body, 'ok');
      expect(r.headers['x-a'], '1');
    });

    test('get without a body sends none', () async {
      final client = MockClient((r) async {
        expect(r.method, 'GET');
        expect(r.bodyBytes, isEmpty);
        return http.Response('', 204);
      });
      expect(
        (await DirectKartkaHttp(client).get(Uri.parse('http://h/'))).ok,
        isTrue,
      );
    });

    group('a dropped keep-alive connection', () {
      const dropped = 'Connection closed before full header was received';
      Future<(int, Object?)> run(String method, String error) async {
        var calls = 0;
        final client = MockClient((r) async {
          calls++;
          if (calls == 1) throw http.ClientException(error, r.url);
          return http.Response('ok', 200);
        });
        try {
          await DirectKartkaHttp(client).send(method, Uri.parse('https://h/'));
          return (calls, null);
        } on Object catch (e) {
          return (calls, e);
        }
      }

      test('a GET or HEAD is sent once more and succeeds', () async {
        expect(await run('GET', dropped), (2, null));
        expect(await run('HEAD', 'Connection reset by peer'), (2, null));
      });

      test('a POST is never sent twice', () async {
        final (calls, error) = await run('POST', dropped);
        expect(calls, 1);
        expect('$error', contains(dropped));
      });

      test('another failure is not retried', () async {
        final (calls, error) = await run('GET', 'Failed host lookup: h');
        expect(calls, 1);
        expect(error, isA<http.ClientException>());
      });
    });

    test('refuses other methods and schemes', () async {
      final kh = DirectKartkaHttp(
        MockClient((_) async => http.Response('', 200)),
      );
      await expectLater(
        kh.send('TRACE', Uri.parse('https://h/')),
        throwsArgumentError,
      );
      await expectLater(
        kh.get(Uri.parse('file:///etc/passwd')),
        throwsArgumentError,
      );
    });
  });

  group('ProxyKartkaHttp', () {
    test('wraps the request for the desktop /proxy', () async {
      late http.Request seen;
      final client = MockClient((r) async {
        seen = r;
        return http.Response(
          'img',
          200,
          headers: {
            '${KartkaWrapper.responseHeaderPrefix}content-type': 'image/jpeg',
            '${KartkaWrapper.responseHeaderPrefix}set-cookie': 'a=b',
            'content-type': 'image/jpeg',
          },
        );
      });
      final kh = ProxyKartkaHttp(client, Uri.parse('http://127.0.0.1:47391/'));
      final r = await kh.post(
        Uri.parse('https://uploads.mangadex.org/a?b=c'),
        headers: {'Referer': 'https://mangadex.org/', 'Content-Type': 'text/x'},
        body: 'ż',
      );
      expect(seen.method, 'POST');
      expect(seen.url.path, KartkaWrapper.proxyPath);
      expect(
        seen.url.queryParameters['url'],
        'https://uploads.mangadex.org/a?b=c',
      );
      expect(seen.headers[KartkaWrapper.apiHeader], '1');
      expect(
        seen.headers['${KartkaWrapper.requestHeaderPrefix}referer'],
        'https://mangadex.org/',
      );
      expect(
        seen.headers['${KartkaWrapper.requestHeaderPrefix}content-type'],
        'text/x',
      );
      expect(utf8.decode(seen.bodyBytes), 'ż');
      expect(r.body, 'img');
      expect(r.headers, {'content-type': 'image/jpeg', 'set-cookie': 'a=b'});
    });

    test("the wrapper's own failure throws with its cause", () async {
      final kh = ProxyKartkaHttp(
        MockClient(
          (_) async => http.Response(
            '',
            502,
            headers: {
              KartkaWrapper.proxyErrorHeader:
                  "SocketException: Failed host lookup: 'h' (OS Error)",
            },
          ),
        ),
        Uri.parse('http://127.0.0.1:47391/'),
      );
      final error = await kh
          .get(Uri.parse('https://h/x'))
          .then<Object>((_) => fail('must throw'), onError: (Object e) => e);
      expect(error, isA<KartkaNetworkException>());
      expect('$error', contains("Failed host lookup: 'h'"));
      expect('$error', contains('uri=https://h/x'));
      expect(isOfflineError(error), isTrue);
      // An upstream 502 (no marker) stays a response.
      final plain = ProxyKartkaHttp(
        MockClient((_) async => http.Response('bad', 502)),
        Uri.parse('http://127.0.0.1:47391/'),
      );
      expect((await plain.get(Uri.parse('https://h/x'))).statusCode, 502);
    });

    test('refuses non-http(s) before reaching the wrapper', () async {
      final kh = ProxyKartkaHttp(
        MockClient((_) async => fail('must not send')),
        Uri.parse('http://127.0.0.1:47391/'),
      );
      await expectLater(kh.get(Uri.parse('ftp://h/')), throwsArgumentError);
    });
  });

  test('the User-Agent is honest and carries no personal identifier', () {
    expect(kartkaUserAgent, startsWith('Kartka/'));
    expect(kartkaUserAgent, contains('https://github.com/kuhyx/kartka'));
    expect(kartkaUserAgent, isNot(contains('@')));
    expect(kartkaUserAgent, isNot(contains('Mozilla')));
  });

  test('wrapper protocol constants are what desktop/ serves', () {
    // Keep in step with desktop/lib/src/protocol.dart (separate package).
    expect(KartkaWrapper.port, 47391);
    expect(KartkaWrapper.apiHeader, 'x-kartka');
    expect(KartkaWrapper.requestHeaderPrefix, 'x-kartka-h-');
    expect(KartkaWrapper.responseHeaderPrefix, 'x-kartka-r-');
    expect(KartkaWrapper.proxyPath, '/proxy');
    expect(KartkaWrapper.proxyErrorHeader, 'x-kartka-proxy-error');
    expect(KartkaWrapper.agentPath, '/agent');
    expect(KartkaWrapper.filesPath, '/files');
    expect(KartkaWrapper.secretsPath, '/secrets');
    expect(KartkaWrapper.oauthPath, '/oauth');
    expect(KartkaWrapper.oauthResultPath, '/oauth/result');
    expect(KartkaWrapper.enginePath, '/engine');
    expect(KartkaWrapper.translatePath, '/translate');
  });
}
