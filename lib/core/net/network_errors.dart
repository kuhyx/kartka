/// Which update-check and download failures are the network's, not the
/// source's, and which server a source's requests go to.
///
/// Matched on the error's text: only `lib/platform` may import `dart:io` or
/// `package:http` (import boundaries), and their exceptions reach here
/// wrapped (`ClientException with SocketException: ...`) anyway. Android
/// extension chapters fetch in Java (OkHttp), and only its message comes
/// back (`ExtensionRuntimeException`), so Java's texts are matched too:
/// `Unable to resolve host "<h>"` is its failed DNS lookup, and a bare
/// `timeout` its socket timeout (07626036: the phone's network dropping
/// mid-check). A bare `Read failed` is dart:io's socket read failing
/// (ECONNRESET, ETIMEDOUT) after the request went out: the HTTP client keeps
/// only that message, not the OS error (9f5d99f4). `Write failed` is the same
/// for the request side (EPIPE on a connection the peer closed, 3df29d71).
/// `Failed to connect to <host>/<ip>:<port>` is OkHttp's: a connect that was
/// refused, reset or had no route; it does not say which (db8ca431).
library;

import 'dart:async';

final _transient = RegExp(
  'Failed host lookup|Unable to resolve host|Network is unreachable|'
  'No route to host|Connection reset|connection abort|Connection closed|'
  'Connection refused|Read failed|Write failed|'
  r'Failed to connect to \S*/|'
  r'Connection timed out|timed out|: timeout\b|^timeout$|HandshakeException',
  caseSensitive: false,
);

final _offline = RegExp(
  'Failed host lookup|Unable to resolve host|Network is unreachable|'
  'No route to host',
  caseSensitive: false,
);

/// Whether [error] is worth retrying: a lookup, connection or timeout
/// failure (Suwayomi's own upstream timeout included), not a source error.
bool isTransientNetworkError(Object error) =>
    error is TimeoutException || _transient.hasMatch('$error');

/// Whether [error] means the server cannot be reached at all (no DNS
/// answer, no route): checking more of its manga would fail the same way.
bool isOfflineError(Object error) => _offline.hasMatch('$error');

final _noAddress = RegExp(
  'Failed host lookup|Unable to resolve host',
  caseSensitive: false,
);

/// Whether [error] is a host name without an address: the site is gone (or
/// this device is offline). A site blocked on this device is not one: the
/// block gives it an address that refuses the connection.
bool isUnresolvedHostError(Object error) => _noAddress.hasMatch('$error');

final _blocked = RegExp(
  'Cloudflare challenge: open the source in WebView|blocks this network|'
  'Cloudflare bypass currently disabled',
  caseSensitive: false,
);

/// Whether [error] is a site's protection refusing this device: a
/// challenge, or a block of the network's address (MangaFire blocked the
/// home one, bcf6a474), or the same in Suwayomi's words ("Cloudflare bypass
/// currently disabled"). Every other request to the site gets the same.
bool isBlockedError(Object error) => _blocked.hasMatch('$error');

final _missingChapter = RegExp(
  r'^(MangadexApiException\(404,|HTTP error (404|410|451)$)',
);

/// Whether [error] is a source's answer that the chapter is no longer there
/// (a title taken off MangaDex keeps its reading position here). "HTTP
/// error" is an extension's word for it: MangaDot's 404 stayed on the
/// screen, though other sources have the manga (bcf6a474).
bool isMissingChapterError(Object error) => _missingChapter.hasMatch('$error');

final _blockingSite = RegExp(r'(\S+) blocks this network');

/// The site that blocks the network, as [error] names it.
String? blockingSite(Object error) =>
    _blockingSite.firstMatch('$error')?.group(1);

final _environment = RegExp(
  'Failed host lookup|Unable to resolve host|Network is unreachable|'
  'No route to host|'
  'Name or service not known|connection abort|Connection reset|'
  'Connection refused|Read failed|Write failed|'
  r'Failed to connect to \S*/|'
  'Timed out waiting for WebView|'
  'Cloudflare challenge: open the source in WebView|blocks this network|'
  r'KartkaHttpException\(50[0234],|not on the server for |gone from |'
  r'^timeout$',
  caseSensitive: false,
);

/// Whether [error] (an error or its logged text) is the environment's
/// state, not a bug: no network or DNS, a dropped connection, our server
/// down (5xx), its upstream site down or slow, a manga the server no
/// longer has, a site's Cloudflare challenge (kuhy solves it once in the
/// WebView, 3c3d4b7b) or block ([isBlockedError]). The screens show these
/// (Retry, "not checked", cached data); they stay in the device log and
/// never become a PC ticket. Suwayomi's own words for a block are not here:
/// the server's setup may be at fault, so they are still reported.
bool isEnvironmentError(Object error) => _environment.hasMatch('$error');

/// The server a source's requests go to: every `suwayomi:*` source is one
/// Suwayomi-Server, anything else its own host.
String serverOf(String sourceId) =>
    sourceId.startsWith('suwayomi:') ? 'suwayomi' : sourceId;
