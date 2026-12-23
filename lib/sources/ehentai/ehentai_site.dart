import 'dart:convert';

import 'package:kartka/core/source/manga_gone_error.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/sources/mangadex/rate_limiter.dart';

/// The site answered with something that is no gallery and no image.
class EhentaiException implements Exception {
  /// Creates the error with [message].
  const new(this.message);

  /// What was wrong.
  final String message;

  @override
  String toString() => 'E-Hentai: $message';
}

/// The site no longer has the gallery.
class EhentaiGone extends EhentaiException implements MangaGoneError {
  /// Creates the error with the site's [message].
  const new(super.message);
}

/// One version of a gallery: its number and the token that opens it.
typedef Gallery = ({String gid, String token});

final _path = RegExp(r'/g/(\d+)/([0-9a-f]+)');

/// The gallery [url] (absolute or a stored path) leads to; null for none.
Gallery? galleryOf(String url) => switch (_path.firstMatch(url)) {
  final m? => (gid: m[1]!, token: m[2]!),
  null => null,
};

/// Requests to e-hentai.org, within the pace the site allows.
class EhentaiSite {
  /// Creates the client over [_http].
  new(this._http, {RateLimiter? limiter})
    : _limiter = limiter ?? RateLimiter(_rules);

  static const _rules = [
    RateRule(host: 'e-hentai.org', max: 4, per: Duration(seconds: 1)),
    RateRule(host: 'api.e-hentai.org', max: 4, per: Duration(seconds: 5)),
  ];

  /// What every request carries; `nw` answers the content warning, which
  /// else stands in the place of some galleries.
  static const headers = {'User-Agent': kartkaUserAgent, 'Cookie': 'nw=1'};

  final KartkaHttp _http;
  final RateLimiter _limiter;

  /// The html at [url].
  Future<String> html(Uri url) async {
    await _limiter.acquire(url);
    final res = await _http.get(url, headers: headers);
    if (res.statusCode == 404) {
      throw const EhentaiGone('the site removed this gallery');
    }
    if (!res.ok) throw KartkaHttpException(url, res.statusCode);
    return res.body;
  }

  /// The html of list page [page] of [g].
  Future<String> gallery(Gallery g, [int page = 0]) => html(
    Uri.https('e-hentai.org', '/g/${g.gid}/${g.token}/', {'p': '$page'}),
  );

  /// What the site's API still knows of [g], removed or not.
  Future<Map<String, Object?>> metadata(Gallery g) async {
    final url = Uri.https('api.e-hentai.org', '/api.php');
    await _limiter.acquire(url);
    final res = await _http.post(
      url,
      headers: {...headers, 'Content-Type': 'application/json'},
      body: jsonEncode({
        'method': 'gdata',
        'gidlist': [
          [int.parse(g.gid), g.token],
        ],
        'namespace': 1,
      }),
    );
    if (!res.ok) throw KartkaHttpException(url, res.statusCode);
    final Object? body;
    try {
      body = jsonDecode(res.body);
    } on FormatException {
      throw EhentaiException(res.body.split('\n').first); // A ban is text.
    }
    return switch (body) {
      {'gmetadata': [{'error': final String error}, ...]} => throw EhentaiGone(
        error,
      ),
      {'gmetadata': [final Map<String, Object?> data, ...]} => data,
      {'error': final String error} => throw EhentaiException(error),
      _ => throw const EhentaiException('no metadata in the answer'),
    };
  }
}

/// [text] with its html entities as characters.
String plainText(String text) => text
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');
