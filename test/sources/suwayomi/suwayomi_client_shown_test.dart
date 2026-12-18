import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';

import 'fakes.dart';

const _ok = '{"data":{"aboutServer":{"name":"S","version":"1"}}}';

/// A call the chapter being opened waits on (its page list) does not queue
/// behind the library's or a warmer's calls for one of the client's slots:
/// a cold start's queue of 1-3 s calls put 20 s on a reader.open (971debc8).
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
  const doc = 'mutation KartkaPages { aboutServer { name version } }';
  late _Http http;
  late SuwayomiClient client;

  setUp(() {
    http = _Http();
    client = SuwayomiClient(http: http, settings: () => fixtureSettings);
  });

  Future<void> call(String tag) => client.run(doc, {'t': tag});

  test('a plain call waits in the queue behind full slots', () {
    fakeAsync((async) {
      for (final t in ['a', 'b', 'c', 'd']) {
        unawaited(call(t));
      }
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c']);
    });
  });

  test('a shown call goes at once beside full slots', () {
    fakeAsync((async) {
      for (final t in ['a', 'b', 'c', 'd']) {
        unawaited(call(t));
      }
      unawaited(runAsShown(() => call('s')));
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c', 's']);
    });
  });

  test('a shown call finishes while the slots stay held', () {
    fakeAsync((async) {
      for (final t in ['a', 'b', 'c']) {
        unawaited(call(t));
      }
      http.gates['s'] = Completer<void>()..complete();
      var done = false;
      unawaited(runAsShown(() => call('s')).then((_) => done = true));
      async.flushMicrotasks();
      expect(done, isTrue);
    });
  });

  test('a lifted call leaves the queue at once (4737fcec)', () {
    fakeAsync((async) {
      for (final t in ['a', 'b', 'c']) {
        unawaited(call(t));
      }
      final lift = Lift();
      unawaited(runLiftable(lift, () => call('w')));
      unawaited(call('d'));
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c']);
      lift();
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c', 'w']);
      http.gates['a']!.complete();
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c', 'w', 'd'], reason: 'w took no slot');
    });
  });

  test('a call made after its lift goes at once', () {
    fakeAsync((async) {
      for (final t in ['a', 'b', 'c']) {
        unawaited(call(t));
      }
      final lift = Lift()..call();
      unawaited(runLiftable(lift, () => call('w')));
      async.flushMicrotasks();
      expect(http.started, ['a', 'b', 'c', 'w']);
    });
  });

  test('a liftable call that got its slot first keeps it', () {
    fakeAsync((async) {
      final lift = Lift();
      unawaited(runLiftable(lift, () => call('w')));
      for (final t in ['a', 'b', 'c']) {
        unawaited(call(t));
      }
      async.flushMicrotasks();
      expect(http.started, ['w', 'a', 'b']);
      lift();
      http.gates['w']!.complete();
      async.flushMicrotasks();
      expect(http.started, ['w', 'a', 'b', 'c']);
    });
  });
}
