import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/platform/page_image.dart';
import 'package:kartka/sources/ehentai/ehentai_images.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';

import 'fakes.dart';

const Gallery _g = (gid: '12', token: 'ab');

/// A list page with links to the images [from] to [to].
String _list(int from, int to) => [
  for (var n = from; n <= to; n++)
    '<a href="https://e-hentai.org/s/0${n}f/12-$n"><div></div></a>',
].join();

String _image(String src) =>
    '<img id="img" src="$src" style="width:1px" />'
    '''<a href="#" id="loadfail" onclick="return nl('7-8')">Reload</a>''';

void main() {
  Uri page(int n) => Uri.parse(EhentaiImages.pageUrl(_g, n));

  test('an image is found on the list page that has it; a list page is '
      'asked for once', () async {
    final fake = FakeSite(
      pages: {
        '/g/12/ab/?p=0': _list(1, 2),
        '/g/12/ab/?p=1': _list(3, 4),
        '/s/01f/12-1': _image('https://a.hath.network/1.jpg'),
        '/s/03f/12-3': _image('https://a.hath.network/3.jpg?a=1&amp;b=2'),
        '/s/04f/12-4': _image('https://a.hath.network/4.jpg'),
      },
    );
    final images = EhentaiImages(fake.site);
    expect('${await images.imageAt(page(1))}', 'https://a.hath.network/1.jpg');
    expect(
      '${await images.imageAt(page(3))}',
      'https://a.hath.network/3.jpg?a=1&b=2',
    );
    expect('${await images.imageAt(page(4))}', 'https://a.hath.network/4.jpg');
    expect(fake.asked, [
      '/g/12/ab/?p=0',
      '/s/01f/12-1',
      '/g/12/ab/?p=1',
      '/s/03f/12-3',
      '/s/04f/12-4',
    ]);
  });

  test('an image asked for again comes from another server', () async {
    final fake = FakeSite(
      pages: {
        '/g/12/ab/?p=0': _list(1, 1),
        '/s/01f/12-1': _image('https://slow.hath.network/1.jpg'),
        '/s/01f/12-1?nl=7-8': _image('https://fast.hath.network/1.jpg'),
      },
    );
    final images = EhentaiImages(fake.site);
    await images.imageAt(page(1));
    expect(
      '${await images.imageAt(page(1))}',
      'https://fast.hath.network/1.jpg',
    );
  });

  test('no such page, no image and the image limit are errors, and a '
      'failed list is asked for again', () async {
    final pages = {'/g/12/ab/?p=0': ''};
    final images = EhentaiImages(FakeSite(pages: pages).site);
    Future<void> fails(int n, String why) => expectLater(
      images.imageAt(page(n)),
      throwsA(isA<Exception>().having((e) => '$e', 'text', contains(why))),
    );
    await fails(1, 'has no page 1');
    pages.remove('/g/12/ab/?p=0');
    await fails(1, 'removed');
    pages['/g/12/ab/?p=0'] = _list(1, 2);
    pages['/s/01f/12-1'] = '<p>nothing</p>';
    pages['/s/02f/12-2'] = _image('https://ehgt.org/g/509.gif');
    await fails(1, 'has no image');
    await fails(2, 'image limit');
  });

  test('only its own hosts are its business', () async {
    final images = EhentaiImages(FakeSite().site);
    for (final url in ['https://ehgt.org/w/1.webp', 'https://x.org/g/1/a/#1']) {
      expect(await images.imageAt(Uri.parse(url)), isNull);
    }
    expect(images.forUrl('https://a.b.hath.network/1.jpg'), {
      'User-Agent': kartkaUserAgent,
    });
    expect(images.forUrl('https://nothath.network/1.jpg'), isEmpty);
    expect(images.forUrl('::'), isEmpty);
  });

  test('the image loader asks where the page is, then loads it', () async {
    final fake = FakeSite(
      pages: {
        '/g/12/ab/?p=0': _list(1, 1),
        '/s/01f/12-1': _image('https://a.hath.network/1.jpg'),
        '/1.jpg': 'bytes',
      },
    );
    final bytes = await PageImageLoader(
      http: fake.http,
      blobs: MemoryBlobStore(),
      imageHeaders: [EhentaiImages(fake.site)],
    ).load(PageRef(index: 0, imageUrl: '${page(1)}'));
    expect(String.fromCharCodes(bytes), 'bytes');
    final last = fake.http.requests.last;
    expect('${last.url}', 'https://a.hath.network/1.jpg');
    expect(last.headers, {'User-Agent': kartkaUserAgent});
  });
}
