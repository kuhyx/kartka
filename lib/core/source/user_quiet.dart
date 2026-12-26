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
    this.now = DateTime.now,
  }) : _touched = now();

  /// How long without a touch is quiet.
  final Duration quiet;

  /// Longest wait of one call once it is its turn.
  final Duration maxHold;

  /// The clock.
  final DateTime Function() now;

  DateTime _touched;
  Future<void> _last = Future.value();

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
      await _idle();
      return await body();
    } finally {
      done.complete();
    }
  }

  Future<void> _idle() async {
    final cap = now().add(maxHold);
    while (true) {
      final at = now();
      final until = _touched.add(quiet);
      final next = until.isBefore(cap) ? until : cap;
      if (!next.isAfter(at)) return;
      await Future<void>.delayed(next.difference(at));
    }
  }
}
