import 'dart:async';
import 'dart:typed_data';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/extension_runtime.dart';

/// When a kept image's fetch started, and whether a warm started it.
typedef PageStart = ({DateTime at, bool warm});

/// Page images fetched ahead for the reader's first pages.
///
/// A MangaFire page costs 0.5-0.9 s on the server, and several at once
/// slow each other (4 at once took up to 1.95 s each). `PageWarmSlot`
/// warms the Continue chapter's first [count] pages here once the details
/// screen loads (the Updates feed warms its first tiles the same way), and
/// the reader loads every image through [load], which serves a warmed one
/// (or joins one still warming) instead of fetching it again.
///
/// One warm fetch runs at a time across all chapters, and a warm waits
/// while the reader fetches a page itself: parallel warms from the Updates
/// feed put the reader's page 4th in line (28fffd0a).
class PageImageWarmer {
  /// A warmer over [_fetch], keeping at most [capacity] images.
  new(
    this._fetch, {
    this.capacity = 40,
    this.count = 3,
    this.now = DateTime.now,
  });

  final Future<Uint8List> Function(PageRef page) _fetch;

  /// Images kept, enough for page 1 of the 20 rows `PageWarmSlot` warms, the
  /// ~14 rows on screen after a scroll and Continue's [count]; the least
  /// recently warmed go first.
  final int capacity;

  /// Pages warmed per chapter, from the page the reader opens on.
  final int count;

  /// The clock [started] reads.
  final DateTime Function() now;

  final _kept = <String, Future<Uint8List>>{}; // Insertion-ordered.
  final _starts = <String, PageStart>{};

  /// Kept fetches that went out as a reader look-ahead ([runAsAhead]) or as
  /// background work and have not landed: they wait behind shown calls in
  /// the source's limiter, and the host cancels the background ones.
  final _aheadOut = <String, Future<Uint8List>>{};

  /// Those of [_aheadOut] sent as background work ([runAsBackground]).
  final _backgroundOut = <String>{};

  /// Count of reader loads currently in flight.
  int _readerLoads = 0;

  /// Completes when the last reader load finishes; null when none in flight.
  Completer<void>? _idle;

  /// Chain of warm runs; only one executes at a time.
  Future<void> _warmChain = Future<void>.value();

  /// The same for background runs ([runAsBackground]): the host holds one
  /// for seconds after a touch, and Continue's page 1 must not wait on it.
  Future<void> _backgroundChain = Future<void>.value();

  /// Whether a warm has nothing to fetch for [url]. A background fetch still
  /// out counts only for another one: the host may hold or cancel it.
  bool _has(String url) =>
      _kept.containsKey(url) &&
      (isBackgroundCall || !_backgroundOut.contains(url));

  /// Stores [future] under [url], evicting oldest until capacity holds: the
  /// reader's own pages first (its session keeps them too), or one chapter
  /// read pushed out the rows warmed for the next tap (0e89adae).
  void _keep(String url, Future<Uint8List> future, {required bool warm}) {
    _kept[url] = future;
    _starts[url] = (at: now(), warm: warm);
    while (_kept.length > capacity) {
      final oldest = _kept.keys.firstWhere(
        (k) => k != url && !_starts[k]!.warm,
        orElse: () => _kept.keys.first,
      );
      _starts.remove(oldest);
      _kept.remove(oldest)?.ignore();
    }
  }

  /// When the kept image of [page] started loading, or null when none is
  /// kept: the reader's page probe times a joined warm from its start.
  PageStart? started(PageRef page) =>
      _kept.containsKey(page.imageUrl) ? _starts[page.imageUrl] : null;

  /// The image of [page]: warmed, warming, or fetched now and kept, so a warm
  /// queued behind it does not fetch it again.
  Future<Uint8List> load(PageRef page) {
    final url = page.imageUrl;
    final kept = _kept[url];
    if (kept != null) {
      // A shown call for a page whose look-ahead is still out joining that
      // call kept it behind every shown call in the limiter for seconds
      // (reader.page 28fffd0a): send it again as the shown page's, and let
      // the first of the two to arrive serve the page.
      // A background one is never just joined: a shown page cancels it.
      final alone = !isAheadCall || _backgroundOut.contains(url);
      if (_aheadOut[url] == kept && alone) return _promote(page, kept);
      return kept;
    }
    _readerLoads++;
    final future = _fetch(page);
    _trackAhead(url, future);
    _keep(url, future, warm: false);
    // On error drop the kept entry so a retry fetches again.
    future
        .then<void>(
          (_) {},
          onError: (Object _) {
            if (identical(_kept[url], future)) _kept.remove(url)?.ignore();
          },
        )
        .ignore();
    future.whenComplete(() {
      if (--_readerLoads == 0) {
        _idle?.complete();
        _idle = null;
      }
    }).ignore();
    return future;
  }

  /// Remembers a look-ahead's fetch until it lands, so a shown call sends
  /// the page again instead of waiting behind it ([_promote]).
  void _trackAhead(String url, Future<Uint8List> future) {
    if (!isAheadCall && !isBackgroundCall) return;
    _aheadOut[url] = future;
    if (isBackgroundCall) _backgroundOut.add(url);
    future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (!identical(_aheadOut[url], future)) return;
      _aheadOut.remove(url);
      _backgroundOut.remove(url);
    }).ignore();
  }

  Future<Uint8List> _promote(PageRef page, Future<Uint8List> ahead) {
    final url = page.imageUrl;
    _readerLoads++;
    final shown = _fetch(page);
    shown.whenComplete(() {
      if (--_readerLoads == 0) {
        _idle?.complete();
        _idle = null;
      }
    }).ignore();
    final both = Completer<Uint8List>();
    var failed = 0;
    void fail(Object e, StackTrace st) {
      if (++failed == 2 && !both.isCompleted) both.completeError(e, st);
    }

    for (final f in [ahead, shown]) {
      f.then<void>((bytes) {
        if (!both.isCompleted) both.complete(bytes);
      }, onError: fail);
    }
    final future = both.future;
    _kept[url] = future;
    _aheadOut.remove(url);
    _backgroundOut.remove(url);
    _trackAhead(url, future); // Sent by a look-ahead: a shown call goes past.
    future
        .then<void>(
          (_) {},
          onError: (Object _) {
            if (identical(_kept[url], future)) _kept.remove(url)?.ignore();
          },
        )
        .ignore();
    return future;
  }

  /// Fetches [count] of [pages] (or [only]) from index [from], one at a time
  /// (the source is rate-limited; the reader's own fetches come first when
  /// it opens). A failure is dropped, so the reader fetches that page again.
  /// Returns false when the host cancelled one for a shown page.
  Future<bool> warm(List<PageRef> pages, {int from = 0, int? only}) {
    final some = pages.skip(from).take(only ?? count).toList();
    final before = isBackgroundCall ? _backgroundChain : _warmChain;
    final run = before.then((_) => _warmNow(some));
    final after = run.then<void>((_) {}, onError: (Object _) {});
    isBackgroundCall ? _backgroundChain = after : _warmChain = after;
    return run;
  }

  /// Fetches [pages] one by one, waiting for reader loads.
  Future<bool> _warmNow(List<PageRef> pages) async {
    for (final page in pages) {
      final url = page.imageUrl;
      if (_has(url)) continue;
      while (_readerLoads > 0) {
        await (_idle ??= Completer<void>()).future;
        if (_has(url)) break;
      }
      if (_has(url)) continue;
      final future = _fetch(page);
      _aheadOut.remove(url);
      _backgroundOut.remove(url);
      _trackAhead(url, future);
      _keep(url, future, warm: true);
      try {
        await future;
      } on Object catch (e) {
        if (identical(_kept[url], future)) _kept.remove(url)?.ignore();
        if (e is ExtensionCallCancelled) return false;
      }
    }
    return true;
  }
}
