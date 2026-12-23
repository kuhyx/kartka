import 'dart:convert';

import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';
import 'package:kartka/sources/mangadex/rate_limiter.dart';

/// The site: [metadata] by gallery number and [pages] by path and query.
class FakeSite {
  /// Creates the site.
  new({this.metadata = const {}, this.pages = const {}});

  /// The API's answer to each gallery number.
  final Map<String, Map<String, Object?>> metadata;

  /// The html of each path (with its query, when it has one).
  final Map<String, String> pages;

  /// What was asked of it.
  late final FakeKartkaHttp http = FakeKartkaHttp(_answer);

  /// A client of it with no wait between requests.
  late final EhentaiSite site = EhentaiSite(http, limiter: RateLimiter([]));

  /// The paths of the html pages that were asked for.
  List<String> get asked => [
    for (final r in http.requests)
      if (r.method == 'GET') _pathOf(r.url),
  ];

  static String _pathOf(Uri u) => u.hasQuery ? '${u.path}?${u.query}' : u.path;

  KartkaResponse _answer(FakeRequest r) {
    if (r.url.host == 'api.e-hentai.org') {
      final asked = jsonDecode(r.body!) as Map<String, Object?>;
      final [gid, _] = (asked['gidlist']! as List<Object?>).single! as List;
      return FakeKartkaHttp.text(
        jsonEncode({
          'gmetadata': [metadata['$gid']],
        }),
      );
    }
    final html = pages[_pathOf(r.url)];
    return FakeKartkaHttp.text(html ?? '', status: html == null ? 404 : 200);
  }
}
