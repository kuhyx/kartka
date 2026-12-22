import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/updates/state/update_runner.dart';

/// One dropped lookup skipped 662 of 684 manga (bcf6a474).
const _noDns = ExtensionRuntimeException(
  'Unable to resolve host "mangafire.to": No address associated with hostname',
);

UpdateResult _found(MangaKey key) =>
    UpdateFound(key, chapters: const [], added: const [], firstCheck: false);

void main() {
  final many = [for (var i = 0; i < 20; i++) mangaKeyOf('suwayomi:1', '/m$i')];

  test('an outage of half a minute skips nothing', () async {
    var clock = Duration.zero;
    final runner = UpdateRunner(
      libraryKeys: () async => many,
      check: (k) async => clock < const Duration(seconds: 30)
          ? UpdateFailed(k, _noDns)
          : _found(k),
      delay: (d) async => clock += d,
    );
    expect((await runner.updateAll()).message, const UpdateSummary().message);
  });

  test("on the phone one site down says nothing about another's", () async {
    final other = mangaKeyOf('suwayomi:2', '/x');
    final runner = UpdateRunner(
      libraryKeys: () async => [...many, other],
      check: (k) async => k == other ? _found(k) : UpdateFailed(k, _noDns),
      hostOf: (id) => id,
      delay: (_) async {},
    );
    final summary = await runner.updateAll();
    expect(summary.notChecked, many.length);
    expect(summary.failed, 0);
  });

  test('off screen the run pauses, and goes on when it is back', () async {
    Completer<void>? away;
    var checks = 0;
    final runner = UpdateRunner(
      libraryKeys: () async => many,
      check: (k) async {
        checks++;
        if (checks == 5) away = Completer<void>();
        return away?.isCompleted ?? true ? _found(k) : UpdateFailed(k, _noDns);
      },
      foreground: () async => await away?.future,
      delay: (_) async {},
    );
    final run = runner.updateAll();
    await pumpEventQueue();
    expect(checks, 5);
    expect(runner.progress, const UpdateProgress(4, 20));
    away!.complete();
    expect((await run).message, const UpdateSummary().message);
  });

  test('a site that hung is asked once more after the rest', () async {
    final slow = many.first;
    final order = <MangaKey>[];
    final done = <int>[];
    final runner = UpdateRunner(
      libraryKeys: () async => many.take(3).toList(),
      check: (k) async {
        order.add(k);
        return k == slow && order.length <= 3
            ? UpdateFailed(k, TimeoutException('hung'))
            : _found(k);
      },
      delay: (_) async {},
    );
    runner.addListener(() {
      if (runner.progress case final p?) done.add(p.done);
    });
    expect((await runner.updateAll()).failed, 0);
    expect(order, [slow, slow, slow, many[1], many[2], slow]);
    expect(done, [0, 1, 2, 3]);
  });
}
