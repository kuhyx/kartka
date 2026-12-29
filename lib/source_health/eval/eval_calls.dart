import 'dart:async';

import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';

const _kinds = {
  'captcha': 'captcha',
  'cloudflare': 'cloudflare',
  r'(?<!\d)429(?!\d)': '429',
  r'(?<!\d)403(?!\d)': '403',
  'webview': 'webview',
};

final _notFound = RegExp(r'(?<!\d)404(?!\d)');

/// The kind of block an error [message] names (`blocking.kinds`), or null.
String? challengeKind(String message) => _kinds.entries
    .where((e) => RegExp(e.key, caseSensitive: false).hasMatch(message))
    .firstOrNull
    ?.value;

/// The requests of one source's check: sent one at a time behind the
/// [EvalGate], each timed and counted.
class EvalCalls {
  /// Creates the counter.
  new(
    this.gate, {
    this.gap = const Duration(milliseconds: 350),
    this.timeout = const Duration(seconds: 15),
  });

  /// Decides when the next request may go.
  final EvalGate gate;

  /// Rest after each request, so the time measured is the source's answer
  /// and not a wait in the extension's own rate limit.
  final Duration gap;

  /// Longest wait for an answer.
  final Duration timeout;

  /// How long each answer took, in ms.
  final times = <int>[];

  /// The block each failed request met; null for another failure.
  final failures = <String?>[];

  /// How many requests failed since the last answer.
  int get failedInRow => _failedInRow;
  var _failedInRow = 0;

  /// Whether the source answered nothing at all.
  bool get isDead => times.isEmpty && failures.length >= 3;

  /// Requests that count.
  int get sent => times.length + failures.length;

  /// Share of the requests that were answered; 0 before the first.
  double get okShare => sent == 0 ? 0 : times.length / sent;

  /// Runs [call]; null when it failed. A call that failed because the
  /// check was held or the network lost meanwhile is sent again and not
  /// counted. [emptyIs404]: some sites answer a search without hits so.
  /// Without [count] (image downloads) nothing is recorded.
  Future<T?> run<T extends Object>(
    Future<T> Function() call, {
    bool emptyIs404 = false,
    bool count = true,
  }) async {
    while (true) {
      await gate.ready();
      final pauses = gate.pauses;
      final watch = Stopwatch()..start();
      try {
        final answer = await runAsBackground(call).timeout(timeout);
        if (count) _answered(watch);
        return answer;
      } on ExtensionCallCancelled {
        // A shown page took its place.
      } on Object catch (e) {
        if (emptyIs404 && _notFound.hasMatch('$e')) {
          if (count) _answered(watch);
          return null;
        }
        final kind = challengeKind('$e');
        if (pauses != gate.pauses) continue;
        if (kind == null && await gate.lostNetwork()) continue;
        if (count) {
          failures.add(kind);
          _failedInRow++;
        }
        return null;
      } finally {
        await Future<void>.delayed(gap);
      }
    }
  }

  void _answered(Stopwatch watch) {
    times.add(watch.elapsedMilliseconds);
    _failedInRow = 0;
  }
}
