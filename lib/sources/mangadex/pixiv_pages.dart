import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/sources/mangadex/mangadex_parse.dart';

/// Pages of a MangaDex chapter that is only a link to a work on pixiv
/// (bcf6a474): MangaDex hosts none of them, pixiv shows them to anyone.
abstract final class PixivPages {
  /// What pixiv wants with its API and image requests; without the Referer
  /// an image is HTTP 403.
  static const Map<String, String> headers = {
    'User-Agent': kartkaUserAgent,
    'Referer': 'https://www.pixiv.net/',
  };

  static final _work = RegExp(r'^/(?:\w\w/)?artworks/(\d+)$');

  /// Where the page list of the work linked as [externalUrl] is; null when
  /// that is no pixiv work.
  static Uri? listOf(String? externalUrl) {
    final link = Uri.tryParse(externalUrl ?? '');
    if (link == null || !'.${link.host}'.endsWith('.pixiv.net')) return null;
    final id = _work.firstMatch(link.path)?.group(1);
    return id == null
        ? null
        : Uri.https('www.pixiv.net', '/ajax/illust/$id/pages');
  }

  /// The pages in the decoded answer [body], in full quality.
  static List<PageRef> of(Json body) {
    final list = body['body'];
    return [
      if (list is List<Object?>)
        for (final (i, page) in list.indexed)
          if (page case {'urls': {'original': final String url}})
            PageRef(index: i, imageUrl: url, headers: headers),
    ];
  }
}
