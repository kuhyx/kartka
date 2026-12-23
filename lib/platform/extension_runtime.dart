import 'dart:async';
import 'dart:typed_data';

/// The in-app runtime for Tachiyomi/Keiyoushi extension APKs (Android
/// only, DOCS-contracts-runtime §18): the `kartka/ext` channel to the
/// Kotlin host in `android/app/src/main/kotlin/com/kuhy/kartka/ext/`.
///
/// Calls and their argument / result maps are listed in §18; the typed
/// layer over them is `lib/sources/device_ext/`.
abstract interface class ExtensionRuntime {
  /// Runs [method] with [args]; throws [ExtensionRuntimeException] when the
  /// host or the extension fails.
  Future<Object?> invoke(String method, [Map<String, Object?> args]);

  /// Image bytes for one page or cover, fetched by the source's own client
  /// so its headers and interceptors (e.g. descrambling) apply.
  Future<Uint8List> image(
    String sourceId, {
    required int index,
    required String url,
    String? imageUrl,
  });

  /// Cancels every background call in flight ([runAsBackground]); each
  /// throws [ExtensionCallCancelled]. Sent when a shown page starts
  /// loading: downloads beside an open made its page list and page 1 take
  /// 1 s each instead of 0.2 s (64f0bd6f).
  Future<void> cancelBackground();

  /// Cancels every look-ahead call in flight ([runAsAhead]); each throws
  /// [ExtensionCallCancelled]. Sent when the reader is left: its look-ahead
  /// images waited in the source's rate limit and held its connections,
  /// and the next open's page 1 waited behind them (1.4-1.8 s).
  Future<void> cancelAhead();

  /// Tells the host a finger is on the screen: downloads of every source
  /// stay quiet for a few seconds, so none is on its way to the source's
  /// limiter when the tap that opens a chapter lands (an open needs two
  /// calls in a row, and one download call sent a moment before held the
  /// second for up to a second: 4737fcec).
  Future<void> touch();
}

/// A background call the host cancelled for a shown page: not a failure,
/// the caller runs it again once the shown page is in.
class ExtensionCallCancelled extends ExtensionRuntimeException {
  /// Creates the error.
  const new() : super('cancelled');
}

final _background = Object();

/// Runs [body] as background work (a download): its [ExtensionRuntime]
/// calls are marked so [ExtensionRuntime.cancelBackground] can stop them.
T runAsBackground<T>(T Function() body) =>
    runZoned(body, zoneValues: {_background: true});

/// Whether the current code runs inside [runAsBackground].
bool get isBackgroundCall => Zone.current[_background] == true;

final _quiet = Object();

/// Runs [body] as quiet work (the auto migration's title searches): a
/// Suwayomi call made inside goes one at a time, and only while no other
/// call is in flight (for a moment at most). Beside a tapped manga's
/// calls they filled the browser's six connections to the wrapper, and
/// its stored chapters waited behind them 1-3 s (details.refresh).
T runAsQuiet<T>(T Function() body) =>
    runZoned(body, zoneValues: {_quiet: true});

/// Whether the current code runs inside [runAsQuiet].
bool get isQuietCall => Zone.current[_quiet] == true;

final _shown = Object();

/// Runs [body] as the page list a tapped chapter waits on: a Suwayomi call
/// made inside never queues for one of the client's slots behind the
/// library's, the details screen's or a warmer's calls (a cold start's
/// queue of 1-3 s calls put 20 s on a reader.open, 971debc8).
T runAsShown<T>(T Function() body) =>
    runZoned(body, zoneValues: {_shown: true});

/// Whether the current code runs inside [runAsShown].
bool get isShownCall => Zone.current[_shown] == true;

/// Turns the calls of a [runLiftable] body into shown ones once [call]ed:
/// a warmed page list a tapped chapter then joins is still queued behind
/// the client's other calls, and the open waited on it (4737fcec).
class Lift {
  final _lifted = Completer<void>();

  /// Lifts the body's calls, queued and later ones.
  void call() {
    if (!_lifted.isCompleted) _lifted.complete();
  }

  /// Whether [call] ran.
  bool get isLifted => _lifted.isCompleted;

  /// Completes on [call].
  Future<void> get lifted => _lifted.future;
}

final _lift = Object();

/// Runs [body] so [lift] can make its calls shown ([runAsShown]) later.
T runLiftable<T>(Lift lift, T Function() body) =>
    runZoned(body, zoneValues: {_lift: lift});

/// The [Lift] of the current [runLiftable] body, if any.
Lift? get currentLift => Zone.current[_lift] as Lift?;

final _ahead = Object();

/// Runs [body] as the reader's look-ahead (later pages, the chapter list,
/// the next chapter's page list): its [ExtensionRuntime] calls wait for a
/// shown page's calls in the host's rate limit, and a shown page's calls
/// ignore their entries. Unlike [runAsBackground] they are never cancelled.
///
/// With [cancellable] false the calls also survive
/// [ExtensionRuntime.cancelAhead]: a grid's covers wait behind a browse
/// page this way (89e1ec6e) but must still arrive when the reader is left.
T runAsAhead<T>(T Function() body, {bool cancellable = true}) => runZoned(
  body,
  zoneValues: {_ahead: true, if (!cancellable) _aheadKept: true},
);

final _aheadKept = Object();

/// Whether the current look-ahead code ([runAsAhead]) is exempt from
/// [ExtensionRuntime.cancelAhead].
bool get isAheadKept => Zone.current[_aheadKept] == true;

/// Whether the current code runs inside [runAsAhead].
bool get isAheadCall => Zone.current[_ahead] == true;

/// A failed [ExtensionRuntime] call, with the extension's own message.
class ExtensionRuntimeException implements Exception {
  /// Creates the error.
  const new(this.message);

  /// What the host or the extension reported.
  final String message;

  @override
  String toString() => message;
}

/// URL scheme of a page or cover served by an in-app extension.
const kartkaExtScheme = 'kartka-ext';

/// The [kartkaExtScheme] URL for image [index] of [sourceId]: [url] is the
/// Tachiyomi page URL, [imageUrl] the direct image URL when known.
String extImageUrl(
  String sourceId, {
  required int index,
  String url = '',
  String? imageUrl,
}) => Uri(
  scheme: kartkaExtScheme,
  host: 'source',
  pathSegments: [sourceId],
  queryParameters: {'i': '$index', 'u': url, 'img': ?imageUrl},
).toString();

/// The source whose extension serves [imageUrl], by its `SourceRef.id`: the
/// URL has the extension's own id, without `suwayomi:`. Null for a plain URL.
String? extImageSource(String imageUrl) {
  final uri = Uri.tryParse(imageUrl);
  return uri != null && uri.scheme == kartkaExtScheme
      ? 'suwayomi:${uri.pathSegments.single}'
      : null;
}

/// Loads a [kartkaExtScheme] URL through [runtime].
Future<Uint8List> loadExtImage(ExtensionRuntime runtime, Uri uri) {
  final q = uri.queryParameters;
  return runtime.image(
    uri.pathSegments.single,
    index: int.parse(q['i'] ?? '0'),
    url: q['u'] ?? '',
    imageUrl: q['img'],
  );
}
