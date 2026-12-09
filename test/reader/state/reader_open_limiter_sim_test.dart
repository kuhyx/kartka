import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/cover_cache.dart';
import 'package:kartka/reader/logic/shown_page_wait.dart';
import 'package:kartka/reader/state/reader_session.dart';

import '../support/fakes.dart';
import 'session_fixture.dart';

/// A source's limiter: 2 requests per rolling second, first come first
/// served, each then takes [latency].
class _Limiter {
  _Limiter(this.latency, this.now);

  final Duration Function() now;
  final Duration latency;
  final _admitted = <Duration>[];
  Future<void> _tail = Future<void>.value();

  Future<void> request() {
    final done = _tail.then((_) async {
      while (true) {
        final at = now();
        _admitted.removeWhere((t) => at - t >= const Duration(seconds: 1));
        if (_admitted.length < 2) break;
        await Future<void>.delayed(
          _admitted.first + const Duration(seconds: 1) - at,
        );
      }
      _admitted.add(now());
    });
    _tail = done;
    return done.then((_) => Future<void>.delayed(latency));
  }
}

class _LimitedSource extends FakeSource {
  _LimitedSource(this.limiter)
    : super(
        chapterList: sessionChapters,
        pageMap: {'/c/2': fakePages('/c/2', 5)},
      );

  final _Limiter limiter;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    await limiter.request();
    return await super.pages(chapterUrl);
  }
}

/// Opens a chapter on a limited source with [covers] grid covers queued on
/// the same limiter; returns the probe reports and the time to page 1.
(Duration, List<String>) _open({
  required bool yieldCovers,
  int covers = 12,
  Duration tap = Duration.zero,
  int latency = 300,
}) {
  late Duration shown;
  late List<String> probes;
  fakeAsync((async) {
    final f = SessionFixture();
    final base = f.clock;
    final limiter = _Limiter(
      Duration(milliseconds: latency),
      () => async.elapsed,
    );
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      ...utf8.encode('x'),
    ]);
    final cache = CoverCache(
      load: (url) async {
        await limiter.request();
        return png;
      },
      releaseGrace: Duration.zero,
    );
    for (var i = 0; i < covers; i++) {
      unawaited(cache.get('https://a.test/$i.jpg'));
    }
    async.flushMicrotasks();
    async.elapse(tap);
    final src = _LimitedSource(limiter);
    f.imageWait = limiter.request;
    final session = f.make(
      source: src,
      shownPages: ShownPageWait(
        onHold: yieldCovers ? cache.yieldTo : null,
        sharedLimit: yieldCovers ? () => cache.loading : null,
      ),
    );
    // The session reads the fixture's clock; keep it on the sandbox's.
    Timer.periodic(const Duration(milliseconds: 10), (_) {
      f.clock = base.add(async.elapsed);
    });
    unawaited(session.open());
    var elapsed = Duration.zero;
    Future<Uint8List>? first;
    while (elapsed < const Duration(seconds: 60)) {
      async.elapse(const Duration(milliseconds: 10));
      elapsed += const Duration(milliseconds: 10);
      if (session.phase == ReaderPhase.ready && first == null) {
        first = session.image(0);
      }
      if (first != null) {
        var done = false;
        unawaited(first.then((_) => done = true));
        async.flushMicrotasks();
        if (done) break;
      }
    }
    shown = elapsed;
    async.elapse(const Duration(seconds: 5));
    probes = [];
    unawaited(
      f.diagnostics.entries().then((es) {
        for (final e in es) {
          if (e.kind == 'reader.open') probes.add(e.error);
        }
      }),
    );
    async.flushMicrotasks();
    session.dispose();
    async.elapse(const Duration(minutes: 2));
  });
  return (shown, probes);
}

void main() {
  test('an open goes before the grid covers on the limiter', () {
    var worstWithout = Duration.zero;
    var worstWith = Duration.zero;
    var without = 0;
    var with_ = 0;
    // The tap lands at every phase of the limiter's second.
    for (var ms = 0; ms < 1000; ms += 100) {
      final tap = Duration(milliseconds: ms);
      final off = _open(yieldCovers: false, tap: tap);
      final on = _open(yieldCovers: true, tap: tap);
      if (off.$1 > worstWithout) worstWithout = off.$1;
      if (on.$1 > worstWith) worstWith = on.$1;
      without += off.$2.length;
      with_ += on.$2.length;
    }
    // ignore: avoid_print
    print(
      'reader.open sandbox, 12 covers queued on a 2-a-second limiter: '
      'worst open to page 1 ${worstWithout.inMilliseconds} ms without the '
      'yield ($without/10 reported), ${worstWith.inMilliseconds} ms with it '
      '($with_/10 reported)',
    );
    // The open still waits for the limiter's window (covers on the wire at
    // the tap are ahead of it), but that is not the open's to report.
    expect(without, 10, reason: 'the probe fires without the fix');
    expect(with_, 0, reason: 'covers on the limiter: nothing to report');
    expect(worstWith, lessThan(worstWithout));
  });

  test('an open with no covers on the limiter is still reported when slow', () {
    final r = _open(yieldCovers: true, covers: 0, latency: 700);
    expect(r.$2, isNotEmpty);
  });
}
