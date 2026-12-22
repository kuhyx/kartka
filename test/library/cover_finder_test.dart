import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/library/cover_finder.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../browse/ui/harness.dart' show onePixelPng;

const _server = 'https://pc.example/api/v1/manga/3200/thumbnail';
const _ext = 'kartka-ext://source/1?i=0&u&img=x';
const _site = 'https://a/1.jpg';

class _Source extends Fake implements MangaSource {
  new({this.cover, this.found = const []});
  String? cover;
  List<MangaSummary> found;
  int asked = 0;

  @override
  Future<MangaDetails> details(String url) async {
    asked++;
    return MangaDetails(
      sourceId: 's',
      url: url,
      title: 'T',
      coverUrl: cover,
      authors: const [],
      genres: const [],
      status: MangaStatus.unknown,
    );
  }

  @override
  Future<SearchPage> search(String query, int page) async =>
      SearchPage(items: found, hasNext: false);
}

MangaSummary _dex(String title, String cover) => MangaSummary(
  sourceId: 'mangadex',
  url: title,
  title: title,
  coverUrl: cover,
);

void main() {
  final loaded = <String>[];
  final dead = <String>{};
  final parked = <String>{};
  late KeyValueStore kv;
  setUp(() {
    loaded.clear();
    dead.clear();
    parked.clear();
    kv = MemoryKeyValueStore();
  });

  CoverFinder finder(
    Map<String, MangaSource> sources, {
    String url = _server,
    String title = 'My Manga!',
    bool phone = true,
  }) {
    final at = DateTime.utc(2026);
    return CoverFinder(
      load: (u) async {
        loaded.add(u);
        if (dead.contains(u)) throw StateError('dead $u');
        return parked.contains(u) ? Uint8List(4) : onePixelPng;
      },
      kv: kv,
      entries: () async => [
        LibraryEntry(
          key: 's|/m',
          sourceId: 's',
          mangaUrl: '/m',
          title: title,
          coverUrl: url,
          addedAt: at,
          updatedAt: at,
        ),
      ],
      source: (id) async => sources[id] ?? (throw StateError('no $id')),
      hasExtensions: phone,
    );
  }

  test('the phone never asks the PC server; the source is asked once '
      '(bcf6a474)', () async {
    final s = _Source(cover: _ext);
    final f = finder({'s': s});
    expect(await f.missing(), [_server]);
    await f.get(_server);
    await f.get(_server);
    expect(loaded, [_ext, _ext]);
    expect(s.asked, 1);
    expect(await f.missing(), isEmpty);
  });

  test('the web build asks its source for a phone-only url', () async {
    final s = _Source(cover: _server);
    await finder({'s': s}, url: _ext, phone: false).get(_ext);
    expect(loaded, [_server]);
  });

  test('a url that loads is used as it is', () async {
    final s = _Source(cover: _ext);
    final f = finder({'s': s}, url: _site);
    expect(await f.missing(), isEmpty);
    await f.get(_site);
    expect(loaded, [_site]);
    expect(s.asked, 0);
  });

  test('a cover that moved on its site is found again', () async {
    final s = _Source(cover: 'https://a/2.jpg');
    final f = finder({'s': s});
    await f.get(_server);
    dead.add('https://a/2.jpg');
    s.cover = 'https://a/3.jpg';
    await f.get(_server);
    expect(loaded.last, 'https://a/3.jpg');
    expect(await kv.get('${CoverFinder.prefix}s|/m'), 'https://a/3.jpg');
  });

  test('a dead site: the same title on MangaDex, never a near one', () async {
    dead.add(_site);
    final md = _Source(
      found: [_dex('My Manga 2', 'no'), _dex('my manga', 'yes')],
    );
    final f = finder({'mangadex': md}, url: _site);
    await f.get(_site);
    expect(loaded, [_site, 'yes']);
    // Not kept as the entry's own cover.
    expect(await kv.get('${CoverFinder.prefix}s|/m'), isNull);
    md.found = [_dex('My Manga 2', 'no')];
    await expectLater(
      f.get(_site),
      throwsA(isA<StateError>().having((e) => e.message, 'm', 'dead $_site')),
    );
    md.found = [_dex('?', 'no')];
    await expectLater(
      finder({'mangadex': md}, url: _site, title: '!!').get(_site),
      throwsStateError,
    );
    expect(loaded, isNot(contains('no')));
  });

  test("a page that is no image is not a cover, but the browse grid's bytes "
      'pass through', () async {
    parked.addAll([_site, 'https://a/2.jpg']);
    final md = _Source(found: [_dex('My Manga', 'yes')]);
    final own = _Source(cover: 'https://a/2.jpg');
    final f = finder({'s': own, 'mangadex': md}, url: _site);
    expect(await f.get(_site), onePixelPng);
    expect(loaded, [_site, 'https://a/2.jpg', 'yes']);
    // In no library entry: nothing to ask.
    parked.add('https://b/1.jpg');
    expect(await f.get('https://b/1.jpg'), hasLength(4));
    await expectLater(
      finder({'s': _Source(), 'mangadex': _Source()}).get(_server),
      throwsStateError,
    );
  });
}
