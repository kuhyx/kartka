import 'dart:async';

import 'package:kartka/platform/extension_runtime.dart';

/// What a MangaFire request meets on the phone: the host's gate
/// (`PaceGate.kt`, limit 2 a second) lets a look-ahead through only into an
/// empty window with no shown call on its way, and then the extension's own
/// limiter serves whoever came first.
class PhoneLimiter {
  /// A limiter on the clock [now].
  new(this.now, {this.answer = const Duration(milliseconds: 200)});

  /// The clock.
  final DateTime Function() now;

  /// How long the site takes to answer.
  final Duration answer;

  /// When each request left for the site.
  final sent = <DateTime>[];

  static const _permits = 2;
  static const _recheck = Duration(milliseconds: 5);

  int _shown = 0;
  int _ahead = 0;
  Future<void> _line = Future.value();

  int get _inWindow {
    final from = now().subtract(const Duration(seconds: 1));
    return sent.where((at) => at.isAfter(from)).length;
  }

  /// One request, in the tier of the calling code. A look-ahead one that is
  /// [cancelled] at the gate is not sent.
  Future<void> request({bool Function()? cancelled}) async {
    final ahead = isAheadCall;
    if (ahead) {
      while (_shown > 0 || _inWindow + _ahead >= _permits - 1) {
        if (cancelled?.call() ?? false) return;
        await Future<void>.delayed(_recheck);
      }
      _ahead++;
    } else {
      _shown++;
    }
    final before = _line;
    final left = Completer<void>();
    _line = left.future;
    await before;
    while (_inWindow >= _permits) {
      await Future<void>.delayed(_recheck);
    }
    sent.add(now());
    ahead ? _ahead-- : _shown--;
    left.complete();
    await Future<void>.delayed(answer);
  }
}
