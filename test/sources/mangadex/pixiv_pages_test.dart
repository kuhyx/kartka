import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/memory/memory_fakes.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/sources/mangadex/mangadex_settings_store.dart';
import 'package:kartka/sources/mangadex/mangadex_source.dart';
import 'package:kartka/sources/mangadex/pixiv_pages.dart';

import 'fakes.dart';

const _none = '{"baseUrl":"https://n","chapter":{"hash":"","data":[]}}';

Canned _chapter(String link) =>
    Canned.body('{"data":{"attributes":{"externalUrl":$link}}}');

const _twoPages =
    '{"error":false,"message":"","body":['
    '{"urls":{"regular":"https://i.pximg.net/m/9_p0.jpg",'
    '"original":"https://i.pximg.net/o/9_p0.jpg"}},'
    '{"urls":{"original":"https://i.pximg.net/o/9_p1.jpg"}}]}';

void main() {
  MangaDexSource over(FakeKartkaHttp http) => MangaDexSource(
    http: http,
    settings: MangadexSettingsStore(MemoryKeyValueStore()),
  );

  test('a chapter that is a link to pixiv is read from pixiv', () async {
    final http = fixtureHttp({
      '/at-home/server/c': [const Canned.body(_none)],
      '/chapter/c': [_chapter('"https://www.pixiv.net/artworks/9#1"')],
      '/ajax/illust/9/pages': [const Canned.body(_twoPages)],
    });
    final pages = await over(http).pages('/chapter/c');
    expect(pages.map((p) => p.index), [0, 1]);
    expect(pages.map((p) => p.imageUrl), [
      'https://i.pximg.net/o/9_p0.jpg',
      'https://i.pximg.net/o/9_p1.jpg',
    ]);
    expect(pages.first.headers['Referer'], 'https://www.pixiv.net/');
    expect(http.requests.last.url.host, 'www.pixiv.net');
    expect(http.requests.last.headers['Referer'], 'https://www.pixiv.net/');
  });

  test('a link to another site, or none, leaves the chapter empty', () async {
    for (final link in ['"https://mangaplus.shueisha.co.jp/v/1"', 'null']) {
      final http = fixtureHttp({
        '/at-home/server/c': [const Canned.body(_none)],
        '/chapter/c': [_chapter(link)],
      });
      expect(await over(http).pages('/chapter/c'), isEmpty);
    }
  });

  test('a work pixiv took down is an error with what pixiv says', () async {
    final http = fixtureHttp({
      '/at-home/server/c': [const Canned.body(_none)],
      '/chapter/c': [_chapter('"https://www.pixiv.net/en/artworks/9"')],
      '/ajax/illust/9/pages': [
        const Canned.body(
          '{"error":true,"message":"Work has been deleted","body":[]}',
          status: 404,
        ),
      ],
    });
    await expectLater(
      over(http).pages('/chapter/c'),
      throwsA(
        isA<MangadexApiException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => '$e', 'text', contains('Work has been deleted')),
      ),
    );
  });

  test('only the page of a pixiv work has a page list', () {
    String? list(String? url) => PixivPages.listOf(url)?.toString();
    const nine = 'https://www.pixiv.net/ajax/illust/9/pages';
    expect(list('https://www.pixiv.net/artworks/9#1'), nine);
    expect(list('https://pixiv.net/en/artworks/9'), nine);
    expect(list('https://www.pixiv.net/users/9'), isNull);
    expect(list('https://notpixiv.net/artworks/9'), isNull);
    expect(list(null), isNull);
    expect(PixivPages.of(const {'body': <Object?>[]}), isEmpty);
    expect(PixivPages.of(const {'error': true}), isEmpty);
  });
}
