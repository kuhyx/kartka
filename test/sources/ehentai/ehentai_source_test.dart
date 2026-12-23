import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/core/source/manga_gone_error.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/image_headers.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:kartka/sources/ehentai/ehentai_feature.dart';
import 'package:kartka/sources/ehentai/ehentai_images.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';
import 'package:kartka/sources/ehentai/ehentai_source.dart';

import 'fakes.dart';

const _url = '/g/12/ab/?nw=always';

const _newer = '''
<div id="gnd"><p>There are newer versions of this gallery available:</p>
<a href="https://e-hentai.org/g/20/cd/">Cats &amp; dogs 2</a>, added 2023-05-27 15:58<br />
<a href="https://e-hentai.org/g/30/ef/">Cats &amp; dogs 3</a>, added 2023-06-01 08:00<br />
</div>''';

void main() {
  test('details are what the API says, with plain characters', () async {
    final fake = FakeSite(
      metadata: {
        '12': {
          'title': 'Cats &amp; dogs &#039;23',
          'thumb': 'https://ehgt.org/w/1.webp',
          'category': 'Non-H',
          'tags': ['artist:ann', 'group:both', 'other:full color', 'solo'],
        },
      },
    );
    final d = await EhentaiSource(fake.site).details(_url);
    expect((d.sourceId, d.url), (EhentaiSource.id, _url));
    expect(d.title, "Cats & dogs '23");
    expect(d.coverUrl, 'https://ehgt.org/w/1.webp');
    expect(d.authors, ['ann', 'both']);
    expect(d.genres, ['Non-H', 'full color']);
    final asked = fake.http.requests.single;
    expect(asked.body, contains('"gidlist":[[12,"ab"]]'));
    expect(asked.headers, containsPair('Cookie', 'nw=1'));
  });

  test('a gallery with no other version is one chapter', () async {
    final fake = FakeSite(
      metadata: {
        '12': {'title': 'Cats', 'posted': '1685203080'},
      },
    );
    final only = (await EhentaiSource(fake.site).chapters(_url)).single;
    expect((only.url, only.name, only.number), (_url, 'v1: Cats', 1));
    expect(only.uploadedAt, DateTime.utc(2023, 5, 27, 15, 58));
    expect(fake.asked, isEmpty, reason: 'the API said it all');
  });

  test('each version is a chapter, the newest first, whichever one the '
      'library has', () async {
    const first = {
      'title': 'Cats',
      'posted': '1685000000',
      'current_gid': '30',
      'current_key': 'ef',
    };
    for (final entry in [_url, '/g/20/cd/?nw=always']) {
      final fake = FakeSite(
        metadata: {
          '12': first,
          '20': {'title': 'Cats 2', 'first_gid': '12', 'first_key': 'ab'},
        },
        pages: {'/g/12/ab/?p=0': _newer},
      );
      final all = await EhentaiSource(fake.site).chapters(entry);
      expect(all.map((c) => c.url), [
        '/g/30/ef/?nw=always',
        '/g/20/cd/?nw=always',
        _url,
      ]);
      expect(all.map((c) => c.name), [
        'v3: Cats & dogs 3',
        'v2: Cats & dogs 2',
        'v1: Cats',
      ]);
      expect(all.map((c) => c.number), [3, 2, 1]);
      expect(all.first.uploadedAt, DateTime.utc(2023, 6, 1, 8));
      expect(
        all.last.uploadedAt,
        DateTime.fromMillisecondsSinceEpoch(1685000000000, isUtc: true),
      );
    }
  });

  test('with the first version removed, the list starts at the one the '
      'library has; with that removed too, the manga is gone', () async {
    final pages = {'/g/20/cd/?p=0': _newer.replaceFirst('/20/cd/', '/25/aa/')};
    final fake = FakeSite(
      metadata: {
        '20': {
          'title': 'Cats 2',
          'first_gid': '12',
          'first_key': 'ab',
          'current_gid': '30',
        },
      },
      pages: pages,
    );
    const own = '/g/20/cd/?nw=always';
    final all = await EhentaiSource(fake.site).chapters(own);
    expect(all.map((c) => c.url), [
      '/g/30/ef/?nw=always',
      '/g/25/aa/?nw=always',
      own,
    ]);
    expect(all.last.name, 'v1: Cats 2');
    pages.clear();
    await expectLater(
      EhentaiSource(fake.site).chapters(own),
      throwsA(isA<MangaGoneError>()),
    );
  });

  test('the pages come from the count alone', () async {
    final fake = FakeSite(
      metadata: {
        '12': {'filecount': '3'},
      },
    );
    final pages = await EhentaiSource(fake.site).pages(_url);
    expect(pages.map((p) => p.index), [0, 1, 2]);
    expect(pages.last.imageUrl, 'https://e-hentai.org/g/12/ab/#3');
    expect(fake.asked, isEmpty);
  });

  test('a gallery the site took down is gone; a ban and a refusal are '
      'errors', () async {
    final gone = FakeSite(
      metadata: {
        '12': {'gid': 12, 'error': 'Key missing, or incorrect key provided.'},
      },
    );
    await expectLater(
      EhentaiSource(gone.site).chapters(_url),
      throwsA(
        isA<MangaGoneError>().having(
          (e) => '$e',
          'text',
          'E-Hentai: Key missing, or incorrect key provided.',
        ),
      ),
    );
    Future<Object?> errorOf(String body, {int status = 200}) async {
      final http = FakeKartkaHttp(
        (_) => FakeKartkaHttp.text(body, status: status),
      );
      try {
        await EhentaiSource(EhentaiSite(http)).details(_url);
      } on Object catch (e) {
        return e;
      }
      return null;
    }

    expect(
      '${await errorOf('Your IP address has been temporarily banned\nx')}',
      'E-Hentai: Your IP address has been temporarily banned',
    );
    expect(
      '${await errorOf('{"error":"Empty JSON Request"}')}',
      'E-Hentai: Empty JSON Request',
    );
    expect('${await errorOf('{}')}', contains('no metadata'));
    expect(await errorOf('', status: 503), isA<KartkaHttpException>());
    await expectLater(
      EhentaiSource(gone.site).pages('/comics/1'),
      throwsA(isA<EhentaiException>()),
    );
  });

  test('the library finds the source; browsing leaves it out', () async {
    final registry = KartkaRegistry.build(memoryPlatform(), [ehentaiFeature]);
    final sources = await registry.maybe<SourceProvider>()!.watch().first;
    final source = sources.single;
    expect(source.ref.id, 'sy-builtin:6901');
    expect(SourceRegistry.browsable(sources), isEmpty);
    expect((await source.popular(1)).items, isEmpty);
    expect((await source.latest(1)).items, isEmpty);
    expect((await source.search('cats', 1)).items, isEmpty);
    expect(registry.all<ImageHeaders>().single, isA<EhentaiImages>());
  });
}
