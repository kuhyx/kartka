import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/reader/data/page_source.dart';

/// A source whose page list is known to fail only after a long wait: the
/// reader shows its failed state at once (icon and Retry, no text), never
/// a `reader.open` report. The message is for logs only.
class SourceKnownSlow extends ReaderLoadException {
  /// An error with a log-only [message].
  const new(super.message);
}

/// The source's page lists need a WebView its server cannot run: a known
/// state the reader shows at once (icon and Retry, no text), never a
/// `reader.open` report. The message is for logs only.
class SourceNeedsWebView extends SourceKnownSlow {
  /// The error, with its fixed message.
  const new()
    : super(
        'This source needs a WebView the server cannot run. '
        'Retry asks it again.',
      );
}

/// The source's last page-list fetch failed after [PageListCache.slowFail]
/// or more (an upstream timeout that is not a WebView one): opens within
/// [PageListCache.slowFailKeep] fail at once instead of waiting that long
/// again (971debc8). Retry asks anyway.
class SourceTimedOutBefore extends SourceKnownSlow {
  /// The error, with its fixed message.
  const new()
    : super(
        'This source\'s last page list failed after a long wait. '
        'Retry asks it again.',
      );
}

/// Page lists fetched ahead (the details screen's Continue chapter) or
/// recently, and the sources whose page lists time out on a WebView.
///
/// AllManga's `fetchChapterPages` waits 20 s and fails on every chapter on
/// Suwayomi v2.4.2366 (971debc8, `DOCS-suwayomi.md`). The first such
/// failure marks the source in [KeyValueStore] with no expiry (a marked
/// source is never fetched, so an expiry would lapse and cost another
/// reported 20 s open); Retry asks with `fresh`, and a success clears
/// the mark. Known-broken Suwayomi sources (none by default) start marked.
class PageListCache {
  /// A cache that keeps its marks in [_kv].
  new(this._kv, {this._now = DateTime.now, this.knownBroken = const {}});

  /// How long a fetched page list is served again.
  static const keep = Duration(minutes: 10);

  /// Key prefix of the marks: `<prefix><sourceId>` = when, UTC ISO-8601.
  static const markPrefix = 'reader.needsWebView.';

  /// Key prefix of the sources that once fetched a page list fine;
  /// `<prefix><sourceId>` = when, UTC ISO-8601.
  static const okPrefix = 'reader.pagesOk.';

  /// Key prefix of the sources whose last page-list fetch failed after
  /// [slowFail] or more; `<prefix><sourceId>` = when, UTC ISO-8601.
  static const slowFailPrefix = 'reader.slowFail.';

  /// Key prefix of the sources whose last page-list fetch succeeded after
  /// [slowFail] or more; `<prefix><sourceId>` = when, UTC ISO-8601.
  static const slowOkPrefix = 'reader.slowOk.';

  /// How long a slow success is remembered. The host's wait is the
  /// source's own (allmanga.to answered nothing for 20 s on 2026-12-20
  /// and the extension then served the list), so the opens that follow
  /// wait the same: the reader shows that wait as a plain spinner, not a
  /// reported one (971debc8). A quick fetch clears it.
  static const slowOkKeep = Duration(days: 7);

  /// A failed fetch that took this long marks its source for
  /// [slowFailKeep] (the 20 s upstream timeouts of 971debc8 that no
  /// WebView text names).
  static const slowFail = Duration(seconds: 10);

  /// How long a slow failure fails the next opens at once. A lapse costs
  /// one more slow open, so it is long; unlike a WebView mark it may lapse,
  /// as a dropped network also fails slowly.
  static const slowFailKeep = Duration(hours: 1);

  /// Names of Suwayomi sources whose page lists time out on a WebView on
  /// the server: they start marked, with no 20 s first fetch, until one
  /// fetch succeeds. Empty by default: AllManga was one on Suwayomi
  /// v2.4.2366 and works on the pinned v2.4.2512 (971debc8,
  /// `DOCS-suwayomi.md`).
  final Set<String> knownBroken;

  final KeyValueStore _kv;
  final DateTime Function() _now;
  final _kept = <String, ({List<PageRef> pages, DateTime at})>{};
  final _inFlight = <String, ({Future<List<PageRef>> pages, Lift lift})>{};

  /// The pages of [chapterUrl] on [source]: in flight, kept, or fetched.
  ///
  /// Throws [SourceNeedsWebView] for a marked source unless [fresh], which
  /// also skips the kept list; a marked source fails at once even while a
  /// fresh fetch of it is in flight.
  Future<List<PageRef>> pages(
    MangaSource source,
    String chapterUrl, {
    bool fresh = false,
  }) async {
    final id = '${source.ref.id}\n$chapterUrl';
    if (!fresh) {
      if (_kept[id] case final k? when _now().difference(k.at) < keep) {
        return k.pages;
      }
      // Before the in-flight join: a Retry's 20 s fetch of a marked source
      // is still running when the user leaves and opens the chapter again,
      // and joining it was a 20 s reader.open on build 591 (971debc8).
      if (await _marked(source)) throw const SourceNeedsWebView();
      if (await _slowFailed(source)) throw const SourceTimedOutBefore();
      if (_inFlight[id] case final running?) {
        // A tapped chapter joining a warm: its call leaves the client's
        // queue, where it waited behind other calls (4737fcec).
        if (isShownCall) running.lift();
        return await running.pages;
      }
    }
    final running = _inFlight[id] ??= _start(source, chapterUrl, id);
    return await running.pages;
  }

  ({Future<List<PageRef>> pages, Lift lift}) _start(
    MangaSource source,
    String chapterUrl,
    String id,
  ) {
    final lift = Lift();
    if (isShownCall) lift();
    final pages = runLiftable(lift, () => _fetch(source, chapterUrl, id));
    // Removed when done; the entry's own future is never awaited here.
    pages.whenComplete(() => _inFlight.remove(id)).ignore();
    return (pages: pages, lift: lift);
  }

  /// The kept page list of [chapterUrl], or null; nothing is fetched.
  List<PageRef>? kept(MangaSource source, String chapterUrl) {
    final k = _kept['${source.ref.id}\n$chapterUrl'];
    return k != null && _now().difference(k.at) < keep ? k.pages : null;
  }

  /// Fetches [chapterUrl]'s page list as background work (a chapter row on
  /// the details screen, before it is tapped), so the open that follows
  /// needs only page 1. Returns false when the host cancelled it for a shown
  /// page: the caller stops asking for more.
  ///
  /// Not in flight for [pages]: an open never joins a call the host may
  /// cancel. Nothing is fetched for a kept list, one already being fetched,
  /// or a marked source; a failure is swallowed, but a slow one marks the
  /// source.
  Future<bool> prefetch(MangaSource source, String chapterUrl) async {
    final id = '${source.ref.id}\n$chapterUrl';
    if (_kept[id] case final k? when _now().difference(k.at) < keep) {
      return true;
    }
    if (_inFlight.containsKey(id) || await _marked(source)) return true;
    final started = _now();
    try {
      final pages = await runAsBackground(() => source.pages(chapterUrl));
      _kept[id] = (pages: pages, at: _now());
      await _markSuccess(source, started);
      return true;
    } on ExtensionCallCancelled {
      return false;
    } on Object catch (e) {
      // A slow failure here is one the user never waits on; marking it
      // makes the open that follows fail at once (971debc8).
      await _markFailure(source, e, started);
      return true;
    }
  }

  /// Fetches ahead; a failure only marks (see [pages]).
  void warm(MangaSource source, String chapterUrl) =>
      pages(source, chapterUrl).ignore();

  Future<List<PageRef>> _fetch(
    MangaSource source,
    String chapterUrl,
    String id,
  ) async {
    final mark = '$markPrefix${source.ref.id}';
    final slowMark = '$slowFailPrefix${source.ref.id}';
    final started = _now();
    try {
      final pages = await source.pages(chapterUrl);
      _kept[id] = (pages: pages, at: _now());
      await _kv.remove(mark);
      await _kv.remove(slowMark);
      await _markSuccess(source, started);
      if (source.ref.origin == SourceOrigin.suwayomi &&
          knownBroken.contains(source.ref.name)) {
        await _kv.set(
          '$okPrefix${source.ref.id}',
          _now().toUtc().toIso8601String(),
        );
      }
      return pages;
    } on Object catch (e) {
      await _markFailure(source, e, started);
      rethrow;
    }
  }

  Future<void> _markSuccess(MangaSource source, DateTime started) async {
    final key = '$slowOkPrefix${source.ref.id}';
    if (_now().difference(started) >= slowFail) {
      await _kv.set(key, _now().toUtc().toIso8601String());
    } else {
      await _kv.remove(key);
    }
  }

  /// Whether [source]'s last page-list fetch succeeded only after
  /// [slowFail] or more: an open of it waits that long again, which is the
  /// source's own and no bug of the open (971debc8).
  Future<bool> knownSlow(MangaSource source) async {
    final raw = await _kv.get('$slowOkPrefix${source.ref.id}');
    final at = raw == null ? null : DateTime.tryParse(raw);
    return at != null && _now().difference(at) < slowOkKeep;
  }

  Future<void> _markFailure(
    MangaSource source,
    Object error,
    DateTime started,
  ) async {
    // A mark would hide the block from the search for another source.
    if (isBlockedError(error)) return;
    if ('$error'.contains('Timed out waiting for WebView')) {
      await _kv.set(
        '$markPrefix${source.ref.id}',
        _now().toUtc().toIso8601String(),
      );
    } else if (_now().difference(started) >= slowFail) {
      await _kv.set(
        '$slowFailPrefix${source.ref.id}',
        _now().toUtc().toIso8601String(),
      );
    }
  }

  Future<bool> _slowFailed(MangaSource source) async {
    final raw = await _kv.get('$slowFailPrefix${source.ref.id}');
    final at = raw == null ? null : DateTime.tryParse(raw);
    return at != null && _now().difference(at) < slowFailKeep;
  }

  Future<bool> _marked(MangaSource source) async {
    final raw = await _kv.get('$markPrefix${source.ref.id}');
    if (raw != null) return true;
    if (source.ref.origin != SourceOrigin.suwayomi) return false;
    if (!knownBroken.contains(source.ref.name)) return false;
    return await _kv.get('$okPrefix${source.ref.id}') == null;
  }
}
