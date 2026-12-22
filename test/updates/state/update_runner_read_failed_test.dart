import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/platform/http_kartka.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';
import 'package:kartka/sources/suwayomi/suwayomi_settings.dart';
import 'package:kartka/updates/state/update_runner.dart';

const _ok = '{"data":{"aboutServer":{"name":"S","version":"1"}}}';

/// 9f5d99f4: `ClientException: Read failed` in `updates.check`, top frame
/// `_complete` (http_kartka.dart). dart:io's socket read failed (ECONNRESET)
/// while the Suwayomi response body was arriving, and the HTTP client keeps
/// only "Read failed": no "Connection reset" in the text, so neither the
/// client's retry nor the runner's took it for a dropped connection, and it
/// went up as a bug.
void main() {
  /// A Suwayomi client over [DirectKartkaHttp] whose answers come from
  /// [answers]: a `String` is a 200 body; `(n, error)` sends the first n
  /// bytes of [_ok], then fails the body stream with error; an `int` is a
  /// bare status.
  (SuwayomiClient, List<String>) client(List<Object> answers) {
    final calls = <String>[];
    final mock = MockClient.streaming((request, body) async {
      await body.drain<void>();
      calls.add(request.url.path);
      final next = answers.removeAt(0);
      return switch (next) {
        final String text => http.StreamedResponse(
          Stream.value(utf8.encode(text)),
          200,
        ),
        (final int cut, final Object error) => http.StreamedResponse(
          (() async* {
            yield utf8.encode(_ok.substring(0, cut));
            throw error;
          })(),
          200,
        ),
        final int status => http.StreamedResponse(
          Stream.value(utf8.encode('')),
          status,
        ),
        _ => throw ArgumentError(next),
      };
    });
    return (
      SuwayomiClient(
        http: DirectKartkaHttp(mock),
        settings: () => const SuwayomiSettings(serverUrl: 'http://s.test/'),
        retryDelay: Duration.zero,
      ),
      calls,
    );
  }

  final readFailed = http.ClientException(
    'Read failed',
    Uri.parse('http://s.test/api/graphql'),
  );

  test('the stored message is a dropped connection, and an environment '
      'state, not a ticket', () {
    const stored = 'ClientException: Read failed, uri=<url>';
    expect(isTransientNetworkError(Exception(stored)), isTrue);
    expect(isOfflineError(Exception(stored)), isFalse);
    expect(isEnvironmentError(stored), isTrue);
  });

  // 3df29d71: the same for the request side, `ClientException: Write failed`.
  test('"Write failed" is a dropped connection too: environment, and the '
      'request is sent again', () async {
    const stored = 'ClientException: Write failed, uri=<url>';
    expect(isTransientNetworkError(Exception(stored)), isTrue);
    expect(isOfflineError(Exception(stored)), isFalse);
    expect(isEnvironmentError(stored), isTrue);
    final (c, calls) = client([
      (
        0,
        http.ClientException(
          'Write failed',
          Uri.parse('http://s.test/api/graphql'),
        ),
      ),
      _ok,
    ]);
    expect(await c.testConnection(), 'S 1');
    expect(calls, hasLength(2));
  });

  test('a body cut by "Read failed" is fetched again', () async {
    final (c, calls) = client([(9, readFailed), _ok]);
    expect(await c.testConnection(), 'S 1');
    expect(calls, hasLength(2));
  });

  test('the update run retries it a bounded number of times, then counts '
      'it failed without a ticket', () async {
    final log = DiagnosticsLog(MemoryBlobStore());
    final (c, calls) = client([for (var i = 0; i < 8; i++) (9, readFailed)]);
    final waits = <Duration>[];
    final key = mangaKeyOf('suwayomi:1', '/a');
    final runner = UpdateRunner(
      libraryKeys: () async => [key],
      check: (k) async {
        try {
          await c.testConnection();
          return UpdateFound(
            k,
            chapters: const [],
            added: const [],
            firstCheck: false,
          );
        } on Object catch (e, s) {
          return UpdateFailed(k, e, s);
        }
      },
      diagnostics: log,
      delay: (d) async => waits.add(d),
    );
    final summary = await runner.updateAll();
    // 4 checks (1 + 2 retries + 1 after the rest), each sent twice by the
    // client: then it stops.
    expect(calls, hasLength(8));
    expect(waits, const [Duration(seconds: 1), Duration(seconds: 2)]);
    expect(summary.failed, 1);
    expect(summary.notChecked, 0);
    final entries = await log.entries();
    expect(entries.single.kind, 'updates.check');
    expect(entries.single.error, contains('Read failed'));
    expect(isUploadedEntry(entries.single), isFalse);
  });

  test('a bad status or a malformed body is not retried and still goes '
      'up', () async {
    for (final answer in <Object>[500, '<html>oops</html>']) {
      final log = DiagnosticsLog(MemoryBlobStore());
      final (c, calls) = client([answer, _ok, _ok]);
      final runner = UpdateRunner(
        libraryKeys: () async => [mangaKeyOf('suwayomi:1', '/a')],
        check: (k) async {
          try {
            await c.testConnection();
            return UpdateFound(
              k,
              chapters: const [],
              added: const [],
              firstCheck: false,
            );
          } on Object catch (e, s) {
            return UpdateFailed(k, e, s);
          }
        },
        diagnostics: log,
        delay: (_) => fail('no retry for $answer'),
      );
      expect((await runner.updateAll()).failed, 1, reason: '$answer');
      expect(calls, hasLength(1), reason: '$answer');
      final entry = (await log.entries()).single;
      expect(isUploadedEntry(entry), isTrue, reason: entry.error);
    }
  });

  test('a real server dropping the connection mid-response: fetched '
      'again', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    var connections = 0;
    server.listen((socket) {
      final first = ++connections == 1;
      socket.listen((_) {
        final body = utf8.encode(_ok);
        socket.add(
          utf8.encode(
            'HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n'
            'content-length: ${body.length}\r\n\r\n',
          ),
        );
        if (first) {
          // Half the body, then the connection is gone.
          socket
            ..add(body.sublist(0, body.length ~/ 2))
            ..destroy();
          return;
        }
        socket.add(body);
        unawaited(socket.close());
      });
    });
    final c = SuwayomiClient(
      http: DirectKartkaHttp(IOClient(HttpClient())),
      settings: () =>
          SuwayomiSettings(serverUrl: 'http://127.0.0.1:${server.port}/'),
      retryDelay: Duration.zero,
    );
    expect(await c.testConnection(), 'S 1');
    expect(connections, 2);
  });
}
