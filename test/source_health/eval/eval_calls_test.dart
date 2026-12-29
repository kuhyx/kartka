import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/source_health/eval/eval_calls.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';

import 'eval_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EvalCalls calls([EvalGate? gate]) => EvalCalls(
    gate ?? openGate(),
    gap: Duration.zero,
    timeout: const Duration(milliseconds: 50),
  );

  test('names the block a message speaks of', () {
    expect(challengeKind('Solve the CAPTCHA in WebView'), 'captcha');
    expect(challengeKind('Cloudflare 403'), 'cloudflare');
    expect(challengeKind('HTTP error 429'), '429');
    expect(challengeKind('HTTP error 403'), '403');
    expect(challengeKind('Open in WebView'), 'webview');
    expect(challengeKind('chapter 14031'), isNull);
  });

  test('counts answers, blocks and other failures', () async {
    final c = calls();
    expect(c.okShare, 0);
    expect(await c.run(() async => 1), 1);
    expect(await c.run<int>(() async => throw StateError('HTTP 429')), isNull);
    expect(await c.run<int>(() async => throw StateError('odd')), isNull);
    expect(c.failures, ['429', null]);
    expect(c.failedInRow, 2);
    expect((c.sent, c.isDead), (3, false));
    expect(c.okShare, closeTo(1 / 3, 1e-9));
    await c.run(() async => 1);
    expect(c.failedInRow, 0);
  });

  test('three failures and no answer make a dead source', () async {
    final c = calls();
    for (var i = 0; i < 3; i++) {
      expect(c.isDead, isFalse);
      // Never answers: the timeout ends it.
      await c.run(() => Completer<int>().future);
    }
    expect(c.isDead, isTrue);
  });

  test('a 404 answers a search, and image loads are not counted', () async {
    final c = calls();
    Future<int> none() async => throw StateError('HTTP error 404');
    expect(await c.run(none, emptyIs404: true), isNull);
    expect((c.times.length, c.failures.length), (1, 0));
    expect(await c.run(none, emptyIs404: true, count: false), isNull);
    expect(await c.run(none, count: false), isNull);
    expect(await c.run(() async => 1, count: false), 1);
    expect(c.sent, 1);
  });

  test('a call cancelled for a shown page is sent again', () async {
    final c = calls();
    var tries = 0;
    final got = await c.run(() async {
      if (++tries == 1) throw const ExtensionCallCancelled();
      return tries;
    });
    expect((got, c.sent), (2, 1));
  });

  test('a failure during a pause or without a network is sent again', () async {
    final online = [false, true];
    final gate = EvalGate(
      online: () async => online.removeAt(0),
      networkPause: Duration.zero,
    );
    final c = calls(gate);
    var tries = 0;
    final got = await c.run(() async {
      switch (++tries) {
        case 1:
          gate
            ..screenChanged(readRoutePattern)
            ..screenChanged('/');
          throw StateError('gone');
        case 2:
          throw StateError('no route to host');
      }
      return tries;
    });
    expect((got, c.sent), (3, 1));
  });
}
