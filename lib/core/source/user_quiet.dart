import 'dart:async';

/// Keeps searches nobody waits for (the automatic migration, the chapter
/// backfill) off the sources while the user taps around. MangaFire serves
/// 2 requests a second and opening a chapter needs both (its page list,
/// then page 1): one such search a second, right up to the tap, held page 1
/// up to 1 s more, although it went as a look-ahead (reader.pagewait,
/// 0e89adae: a tap 4 s after the app started).
///
/// Starting the app counts as a touch: the first tap comes seconds later.
class UserQuiet {
  /// Quiet once [quiet] passed without a touch; a call waits at most
  /// [maxHold] for that, so work moves on in a long session too.
  new({
    this.quiet = const Duration(seconds: 10),
    this.maxHold = const Duration(minutes: 1),
    this.gap = const Duration(milliseconds: 1100),
    this.now = DateTime.now,
  }) : _touched = now();

  /// How long without a touch is quiet.
  final Duration quiet;

  /// Longest wait of one call once it is its turn.
  final Duration maxHold;

  /// Least time between the starts of two such calls to one source. Sent
  /// sooner, the second one sits in the phone's gate until the source's
  /// window (1 s) is empty and leaves it although the user has tapped since
  /// (d4a6f1c5).
  final Duration gap;

  /// The clock.
  final DateTime Function() now;

  DateTime _touched;
  Future<void> _last = Future.value();
  final _turns = <String, DateTime>{};

  /// The user touched the app, or came back to it.
  void touched() => _touched = now();

  /// Runs [body] once every earlier one settled and the user is quiet: one
  /// at a time, so a touch finds at most one request on a source. A timeout
  /// belongs inside [body], or the wait for quiet counts against it.
  Future<T> run<T>(Future<T> Function() body) async {
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    try {
      await before;
      await _turn('', () => _idle(quiet, maxHold, null));
      return await body();
    } finally {
      done.complete();
    }
  }

  /// Waits for a turn on [sourceId]: [idle], and [gap] after the last turn
  /// there. For lists fetched one after another (an update run).
  Future<void> turn(String sourceId, {DateTime? since}) =>
      _turn(sourceId, () => idle(since: since));

  Future<void> _turn(String id, Future<void> Function() idle) async {
    while (true) {
      await idle();
      final last = _turns[id];
      final left = last == null ? Duration.zero : gap - now().difference(last);
      if (left <= Duration.zero) break;
      await Future<void>.delayed(left);
    }
    _turns[id] = now();
  }

  /// Waits until [quiet] passed without a touch, [maxHold] at most. For
  /// work the user started or sees (an update run, the images after page 1):
  /// a shorter hold than [run]'s, and callers do not wait for each other.
  ///
  /// Touches up to [since] do not count, so the tap that started the work
  /// does not hold it.
  Future<void> idle({
    Duration quiet = const Duration(seconds: 5),
    Duration maxHold = const Duration(seconds: 15),
    DateTime? since,
  }) => _idle(quiet, maxHold, since);

  Future<void> _idle(Duration quiet, Duration maxHold, DateTime? since) async {
    final cap = now().add(maxHold);
    while (true) {
      if (since != null && !_touched.isAfter(since)) return;
      final at = now();
      final until = _touched.add(quiet);
      final next = until.isBefore(cap) ? until : cap;
      if (!next.isAfter(at)) return;
      await Future<void>.delayed(next.difference(at));
    }
  }
}
