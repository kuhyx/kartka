part of 'reader_session.dart';

/// The shown page's wait (28fffd0a): timed by [PageWaitProbe], reported
/// by step, and held on [ReaderDeps.shownPages] so background work on the
/// same source waits for it.
extension _Wait on ReaderSession {
  /// The bytes of the page at [flat], in the queue's turn; see `image`.
  Future<Uint8List> _image(int flat) {
    final isShown = flat == strip.offsetOf(segment) + page;
    // The shown page is fetched at once, never queued: a failed one (its
    // entry evicted) asked again waited behind every look-ahead of the
    // queue (reader.pagewait `waited on queue`, 4991bfc8).
    final bytes = isShown ? _cache!.get(flat) : _cache!.waitFor(flat);
    if (isShown) {
      // The open's first shown page, or the first page past a chapter edge.
      final edge = _landing
          ? 'open'
          : (page == 0 && segment > 0 ? 'advance' : null);
      _landing = false;
      if (_cache!.peek(flat) == null) {
        _pageWait.asked(flat, bytes, edge: edge);
      }
    }
    final ref = isShown ? _flat[flat] : null;
    return bytes.onError<Object>((e, stack) {
      if (ref != null) unawaited(_readElsewhere(ref, e));
      return _pageFailed(e, stack);
    });
  }

  /// Loads page [i], telling the probe when its fetch started: now, or
  /// when the warm or earlier load it joined did.
  Future<Uint8List> _fetchPage(int i) {
    final ref = _flat[i];
    // Only the shown page's fetch goes first in the source's rate limit:
    // the look-aheads of a chapter just left queued ahead of the next open's
    // page 1 (1.4-1.6 s on opens in a row).
    final shown = i == strip.offsetOf(segment) + page;
    final Future<Uint8List> bytes;
    if (shown) {
      if (_promotions.keys.any((j) => j != i)) {
        _contended.add(i);
      } else {
        _contended.remove(i);
      }
      bytes = deps.loadImage(ref);
    } else {
      // A look-ahead call keeps its place behind the shown page's calls on
      // the source's limiter even once the reader reaches its page: then
      // [_holdShown] sends the fetch again as the shown page's, and the
      // first of the two to arrive serves it.
      final ahead = runAsAhead(() => deps.loadImage(ref));
      final promote = _promotions[i] = Completer<void>();
      bytes = Future.any([ahead, promote.future.then((_) => _sendShown(ref))]);
      unawaited(
        ahead.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
          if (identical(_promotions[i], promote)) _promotions.remove(i);
        }),
      );
    }
    final start = deps.imageStarted?.call(ref);
    _pageWait.started(i, at: start?.at, warm: start?.warm ?? false);
    return bytes;
  }

  /// The page at [current] is the one shown: while it loads, the gate
  /// holds background work on sources back.
  void _holdShown(int current) {
    final cache = _cache;
    final gate = deps.shownPages;
    if (cache == null || cache.peek(current) != null) return;
    _promoteShown();
    if (gate == null) return;
    gate.hold(this, cache.get(current));
  }

  /// Sends the shown page's fetch again at the shown page's priority when
  /// it was reached with its look-ahead still out, at once: a look-ahead
  /// held in the source's limiter behind shown calls, given 400 ms before
  /// this, plus the host's own 0.5-0.9 s for the shown call put the page
  /// over 1 s (reader.pagewait `waited on prefetch`, 202997cb). The first
  /// of the two calls to land serves it. Only the page shown is sent, and
  /// always: a page passed was sent when it was shown, and a cap of two
  /// such calls out left a third page turned to faster than the host
  /// serves on its held look-ahead until one landed (202997cb on 757).
  void _promoteShown() {
    final cache = _cache;
    if (_disposed || cache == null || segments.isEmpty) return;
    final current = strip.offsetOf(segment) + page;
    if (cache.peek(current) != null) return;
    _promotions.remove(current)?.complete();
  }

  /// The shown page's fetch of a look-ahead's page ([_promoteShown]).
  Future<Uint8List> _sendShown(PageRef ref) => deps.loadImage(ref);

  /// The page probe's report (28fffd0a): the shown page [flat] spun 1 s or
  /// more, mostly on [step]. Names the source and the image host's domain,
  /// never the time: the perf.slow report has it, and one text per step
  /// and source keeps it to one board ticket each.
  void _pageSlow(int flat, String step, Duration _) {
    final log = deps.diagnostics;
    if (log == null || flat >= _flat.length) return;
    // Covers ahead of an open on the source's limiter hold its page 1 for
    // the limiter's window, as the open probe already knows: quiet, as it
    // is (reader.pagewait `waited on open`, 0e89adae). A page the open
    // joined from a warm waits on the same window: the warm's fetch queued
    // behind the covers too (reader.pagewait `waited on warm`, 2dbea8fa).
    if ((step == 'open' || step == 'warm') && _openShared) return;
    // A page turned to with a look-ahead still out on the host shares the
    // host with it; the call cannot be recalled, so the wait is the host's
    // (reader.pagewait `waited on turn`, 7495dc28).
    final contended = _contended.remove(flat);
    if (step == 'turn' && contended) return;
    final from = PageWaitProbe.domain(_flat[flat].imageUrl);
    ErrorReporter.of(log).report(
      'reader.pagewait',
      ReaderLoadException(
        'ReaderProbe: $sourceId page waited on $step from $from',
      ),
      stack: StackTrace.current,
      sourceId: sourceId,
    );
  }
}
