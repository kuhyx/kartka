import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';

import 'fakes.dart';

const _ok = '{"data":{"aboutServer":{"name":"S","version":"1"}}}';

/// A quiet call (the auto migration's searches) goes alone and waits for
/// the other calls, so a tapped manga's calls are not queued behind it in
/// the browser's six connections to the wrapper (details.refresh).
class _Http extends KartkaHttp {
  final started = <String>[];
  final gates = <String, Completer<void>>{};

  @override
  Future<KartkaResponse> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final tag = RegExp(r'"variables":\{"t":"(\w+)"').firstMatch(body!)![1]!;
    started.add(tag);
    await (gates[tag] ??= Completer<void>()).future;
    return FakeKartkaHttp.text(_ok);
  }
}

void main() {
  const doc = 'query KartkaAbout { aboutServer { name version } }';
  late _Http http;
  late SuwayomiClient client;

  setUp(() {
    http = _Http();
    client = SuwayomiClient(http: http, settings: () => fixtureSettings);
  });

  Future<void> call(String tag) => client.run(doc, {'t': tag});
  Future<void> quiet(String tag) => runAsQuiet(() => call(tag));

  test('a quiet call waits for a call in flight, then goes', () {
    fakeAsync((async) {
      unawaited(call('a'));
      unawaited(quiet('q'));
      async.flushMicrotasks();
      expect(http.started, ['a']);
      http.gates['a']!.complete();
      async.flushMicrotasks();
      expect(http.started, ['a', 'q']);
    });
  });

  test('quiet calls go one at a time', () {
    fakeAsync((async) {
      unawaited(quiet('q1'));
      unawaited(quiet('q2'));
      async.flushMicrotasks();
      expect(http.started, ['q1']);
      http.gates['q1']!.complete();
      async.flushMicrotasks();
      expect(http.started, ['q1', 'q2']);
    });
  });

  test('a call in flight holds a quiet one back only for a moment', () {
    fakeAsync((async) {
      unawaited(call('a'));
      unawaited(quiet('q'));
      async.elapse(const Duration(seconds: 1));
      expect(http.started, ['a']);
      async.elapse(const Duration(seconds: 1));
      expect(http.started, ['a', 'q']);
    });
  });

  test('a call made while a quiet one runs is not held back', () {
    fakeAsync((async) {
      unawaited(quiet('q'));
      unawaited(call('a'));
      async.flushMicrotasks();
      expect(http.started, ['q', 'a']);
    });
  });
}
