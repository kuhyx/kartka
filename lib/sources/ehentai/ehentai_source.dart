import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/library_only.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/sources/ehentai/ehentai_images.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';

/// Opens the library entries that came from TachiyomiSY's built-in E-Hentai
/// source, which no extension replaces (bcf6a474).
///
/// A gallery is the manga; each version its uploader made of it is a chapter.
class EhentaiSource implements MangaSource, LibraryOnly {
  /// Creates the source over [_site].
  const new(this._site);

  /// The id the backup import gives these entries.
  static const id = 'sy-builtin:6901';

  static final _version = RegExp(
    '<a href="([^"]+)">([^<]*)</a>, added ([0-9-]+ [0-9:]+)',
  );

  final EhentaiSite _site;

  @override
  SourceRef get ref => const SourceRef(
    id: id,
    name: 'E-Hentai',
    lang: 'all',
    origin: SourceOrigin.native,
  );

  @override
  Future<SearchPage> popular(int page) async => SearchPage.empty;

  @override
  Future<SearchPage> latest(int page) async => SearchPage.empty;

  @override
  Future<SearchPage> search(String query, int page) async => SearchPage.empty;

  static Gallery _gallery(String url) =>
      galleryOf(url) ?? (throw EhentaiException('no gallery at $url'));

  static String _url(Gallery g) => '/g/${g.gid}/${g.token}/?nw=always';

  @override
  Future<MangaDetails> details(String mangaUrl) async {
    final data = await _site.metadata(_gallery(mangaUrl));
    final tags = [...?data['tags'] as List<Object?>?].whereType<String>();
    List<String> of(String kind) => [
      for (final t in tags)
        if (t.startsWith('$kind:')) t.substring(kind.length + 1),
    ];
    return MangaDetails(
      sourceId: id,
      url: mangaUrl,
      title: plainText('${data['title']}'),
      coverUrl: data['thumb'] as String?,
      authors: [...of('artist'), ...of('group')],
      genres: ['${data['category']}', ...of('other')],
    );
  }

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    final own = _gallery(mangaUrl);
    final data = await _site.metadata(own);
    var first = switch (data) {
      {'first_gid': final String gid, 'first_key': final String token} => (
        gid: gid,
        token: token,
      ),
      _ => own,
    };
    var html = '';
    if (first != own || data['current_gid'] is String) {
      // A version lists the newer ones only, so the first lists them all.
      try {
        html = await _site.gallery(first);
      } on EhentaiGone {
        if (first == own) rethrow;
        html = await _site.gallery(first = own);
      }
    }
    final oldest = first == own ? data : await _site.metadata(first);
    final posted = int.tryParse('${oldest['posted']}');
    final versions = [
      (
        gallery: first,
        title: '${oldest['title']}',
        at: posted == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(posted * 1000, isUtc: true),
      ),
      for (final m in _version.allMatches(html))
        if (galleryOf(m[1]!) case final g?)
          (gallery: g, title: m[2]!, at: DateTime.tryParse('${m[3]}Z')),
    ];
    return [
      for (final (i, v) in versions.indexed)
        ChapterInfo(
          url: _url(v.gallery),
          name: 'v${i + 1}: ${plainText(v.title)}',
          number: i + 1,
          uploadedAt: v.at,
        ),
    ].reversed.toList();
  }

  /// The API's count is enough: [EhentaiImages] finds each image when it is
  /// shown, so a gallery of 1800 images opens as fast as one of 7.
  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    final g = _gallery(chapterUrl);
    final count = int.tryParse('${(await _site.metadata(g))['filecount']}');
    return [
      for (var i = 0; i < (count ?? 0); i++)
        PageRef(index: i, imageUrl: EhentaiImages.pageUrl(g, i + 1)),
    ];
  }
}
