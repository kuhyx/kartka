import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/image_headers.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';

/// Finds the image of a page when it is shown: the site gives an image an
/// address that runs out, two html pages away from the gallery.
class EhentaiImages implements ImageAddress {
  /// Creates the finder over [_site].
  new(this._site);

  static final _links = RegExp(r'https://e-hentai\.org/s/[0-9a-f]+/\d+-\d+');
  static final _image = RegExp('<img id="img" src="([^"]+)"');
  static final _otherServer = RegExp(r"nl\('([^']+)'\)");
  static const _keptLists = 60;

  final EhentaiSite _site;
  final _lists = <String, Future<List<String>>>{};
  final _next = <String, String>{};

  /// The address of page [number] (from 1) of [g], for [imageAt].
  static String pageUrl(Gallery g, int number) =>
      'https://e-hentai.org/g/${g.gid}/${g.token}/#$number';

  @override
  Map<String, String> forUrl(String url) {
    final host = '.${Uri.tryParse(url)?.host ?? ''}';
    final ours = ['.e-hentai.org', '.ehgt.org', '.hath.network'];
    return ours.any(host.endsWith)
        ? const {'User-Agent': kartkaUserAgent}
        : const {};
  }

  @override
  Future<Uri?> imageAt(Uri url) async {
    final g = url.host == 'e-hentai.org' ? galleryOf(url.path) : null;
    final number = int.tryParse(url.fragment);
    if (g == null || number == null) return null;
    final link = await _linkOf(g, number);
    // Asked again, the image did not load: another server has it too.
    final html = await _site.html(
      Uri.parse(link).replace(
        queryParameters: _next[link] == null ? null : {'nl': _next[link]},
      ),
    );
    if (_otherServer.firstMatch(html)?[1] case final nl?) _next[link] = nl;
    final image = _image.firstMatch(html)?[1];
    if (image == null) {
      throw EhentaiException('page $number of ${g.gid} has no image');
    }
    if (image.endsWith('/509.gif')) {
      throw const EhentaiException('the image limit of the site is reached');
    }
    return Uri.parse(plainText(image));
  }

  Future<String> _linkOf(Gallery g, int number) async {
    final first = await _list(g, 0);
    final links = number <= first.length || first.isEmpty
        ? first
        : await _list(g, (number - 1) ~/ first.length);
    return links.firstWhere(
      (l) => l.endsWith('/${g.gid}-$number'),
      orElse: () =>
          throw EhentaiException('gallery ${g.gid} has no page $number'),
    );
  }

  /// The links on list page [page] of [g]; the last [_keptLists] are kept.
  Future<List<String>> _list(Gallery g, int page) {
    final key = '${g.gid}/$page';
    if (_lists[key] case final kept?) return kept;
    if (_lists.length >= _keptLists) _lists.remove(_lists.keys.first);
    final list = _site
        .gallery(g, page)
        .then((html) => [for (final m in _links.allMatches(html)) m[0]!]);
    _lists[key] = list;
    return list.then(
      (links) {
        if (links.isEmpty) _lists.remove(key);
        return links;
      },
      onError: (Object e, StackTrace s) {
        _lists.remove(key);
        Error.throwWithStackTrace(e, s);
      },
    );
  }
}
