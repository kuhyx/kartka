import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/title_lookup.dart';
import 'package:kartka/library/cover_finder.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

import '../browse/ui/harness.dart' show onePixelPng;

const _server = 'https://pc.example/api/v1/manga/3200/thumbnail';
const _ext = 'kartka-ext://source/1?i=0&u&img=x';
const _site = 'https://a/1.jpg';

class _Source extends Fake implements MangaSource {
  new({this.cover, this.found = const [], this.error});
  Object? error;
  String? cover;
  List<MangaSummary> found;
  int asked = 0;

  @override
  Future<MangaDetails> details(String url) async {
    asked++;
    if (error case final e?) throw e;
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

  bool hangs = false;
  int searched = 0;

  @override
  Future<SearchPage> search(String query, int page) {
    searched++;
    if (hangs) return Completer<SearchPage>().future;
    return Future.value(SearchPage(items: found, hasNext: false));
  }
}

class _Lookup implements TitleLookup {
  List<TitleInfo> series = [];
  final asked = <String>[];

  /// Longest title, in words, that finds anything.
  int longest = 99;
  Object? error;

  @override
  Future<List<TitleInfo>> lookup(String title) async {
    asked.add(title);
    if (error case final e?) throw e;
    return title.split(' ').length > longest ? const [] : series;
  }
}

TitleInfo _series(String title, String? cover, [List<String> alt = const []]) =>
    (
      title: title,
      altTitles: alt,
      authors: const [],
      description: null,
      coverUrl: cover,
    );

MangaSummary _hit(String title, String cover) =>
    MangaSummary(sourceId: 'o', url: title, title: title, coverUrl: cover);

void main() {
  final loaded = <String>[];
  final dead = <String>{};
  final parked = <String>{};
  var deadWith = 'dead';
  late KeyValueStore kv;
  late _Lookup names;
  late _Lookup others;
  var now = DateTime.utc(2026);
  setUp(() {
    loaded.clear();
    dead.clear();
    parked.clear();
    deadWith = 'dead';
    kv = MemoryKeyValueStore();
    names = _Lookup();
    others = _Lookup();
  });

  CoverFinder finder(
    Map<String, MangaSource> sources, {
    String url = _server,
    String title = 'My Manga!',
    String path = '/m',
    bool phone = true,
    Duration timeout = const Duration(seconds: 30),
  }) {
    final at = DateTime.utc(2026);
    return CoverFinder(
      timeout: timeout,
      load: (u) async {
        loaded.add(u);
        if (dead.contains(u)) throw StateError('$deadWith $u');
        return parked.contains(u) ? Uint8List(4) : onePixelPng;
      },
      kv: kv,
      entries: () async => [
        LibraryEntry(
          key: 's|$path',
          sourceId: 's',
          mangaUrl: path,
          title: title,
          coverUrl: url,
          addedAt: at,
          updatedAt: at,
        ),
        for (final id in sources.keys)
          if (id != 's')
            LibraryEntry(
              key: '$id|/x',
              sourceId: id,
              mangaUrl: '/x',
              title: 'X',
              addedAt: at,
              updatedAt: at,
            ),
      ],
      source: (id) async => sources[id] ?? (throw StateError('no $id')),
      hasExtensions: phone,
      lookups: () => [names, others],
      now: () => now,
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

  test('a dead site: the series of one of whose names is the title, never '
      'a near one', () async {
    dead.add(_site);
    names.series = [
      _series('My Manga 2', 'no'),
      _series('My Manga', null),
      _series('Ore no Manga', 'yes', ['my manga']),
    ];
    final f = finder({}, url: _site);
    await f.get(_site);
    expect(loaded, [_site, 'yes']);
    // Not kept as the entry's own cover.
    expect(await kv.get('${CoverFinder.prefix}s|/m'), isNull);
    names.series = [_series('My Manga 2', 'no')];
    await expectLater(
      f.get(_site),
      throwsA(isA<StateError>().having((e) => e.message, 'm', 'dead $_site')),
    );
    expect(loaded, isNot(contains('no')));
  });

  test('a long name that finds nothing is looked up by its first words, and '
      'still has to be the whole name (bcf6a474)', () async {
    const title =
        'Otaku tomodachi ga aru hi totsuzen otaku ni yasashii gyaru '
        'otokonoko ni natte kita';
    names
      ..longest = 5
      ..series = [
        _series('Otaku Tomodachi ga Aru Neko', 'other'),
        _series('My Otaku Friend', 'yes', [
          'Otaku Tomodachi ga Aru Hi Totsuzen Otaku ni Yasashii Gyaru Otoko '
              'no Ko ni Nattekita',
        ]),
      ];
    await finder({}, title: title).get(_server);
    expect(names.asked, [title, 'Otaku tomodachi ga aru hi']);
    expect(loaded, ['yes']);
  });

  test('the second catalogue is asked for what the first one does not have, or '
      'when the first one fails (bcf6a474)', () async {
    names.series = [_series('My Manga', 'first')];
    others.series = [
      _series('Boku no Manga', 'second', ['My Manga']),
    ];
    await finder({}).get(_server);
    expect(others.asked, isEmpty);
    names.series = [];
    await finder({}).get(_server);
    names.error = StateError('MangaDex is down');
    await finder({}).get(_server);
    expect(loaded, ['first', 'second', 'second']);
  });

  test("the name in the manga's address counts, a site's own words in a "
      'title do not (bcf6a474)', () async {
    names.series = [_series('Kommunismus – Full Color Edition', 'yes')];
    await finder(
      {},
      title: 'Communism',
      path: '/title/mv5r8-kommunismus-full-color-edition',
    ).get(_server);
    expect(names.asked, ['Communism', 'kommunismus full color edition']);
    names.series = [_series('Touhou - Kaisouroku (Doujinshi)', 'yes')];
    final title = 'Touhou Project dj - Kaisouroku';
    await finder({}, title: title).get(_server);
    names.series = [_series('Tonari no Seki', 'yes')];
    await finder(
      {},
      title: 'Japanese flag icon Tonari no Seki',
      path: '/manga/BqeY/japanese-flag-icon-tonari-no-seki',
    ).get(_server);
    expect(names.asked.last, 'Tonari no Seki');
    names.series = [_series('The Senpai', 'yes')];
    await finder({}, title: 'The Senpai (3-page Manga)').get(_server);
    expect(loaded, ['yes', 'yes', 'yes', 'yes']);
  });

  test('a cover whose site is gone comes from the Internet Archive last, one '
      'whose site only refuses does not (bcf6a474)', () async {
    dead.add(_site);
    await expectLater(finder({}, url: _site).get(_site), throwsStateError);
    expect(loaded, [_site]);
    deadWith = "SocketException: Failed host lookup: 'a'";
    names.series = [_series('My Manga', 'yes')];
    await finder({}, url: _site).get(_site);
    expect(loaded.skip(1), [_site, 'yes']);
    names.series = [];
    await finder({}, url: _site).get(_site);
    expect(loaded.last, 'https://web.archive.org/web/2id_/$_site');
  });

  test('a letter doubled at the end of the address is left out first '
      '(bcf6a474)', () async {
    others.series = [_series('Lunch Zake', 'yes')];
    await finder(
      {},
      title: 'Lunch Sake',
      path: '/title/xvoj8-lunch-zakee',
    ).get(_server);
    expect(others.asked, ['Lunch Sake', 'lunch zake']);
    expect(names.asked.last, 'lunch zakee');
    expect(loaded, ['yes']);
  });

  test('else the same title in another source of the library', () async {
    final o = _Source(found: [_hit('My Manga 2', 'no'), _hit('My Manga', 'o')]);
    await finder({'o': o}).get(_server);
    expect(loaded, ['o']);
  });

  test('a search that never ends is given up, for the next source and the '
      'next covers too (bcf6a474)', () async {
    final slow = _Source()..hangs = true;
    final f = finder({
      'a': slow,
      'b': _Source(found: [_hit('My Manga', 'b')]),
    }, timeout: const Duration(milliseconds: 5));
    await f.get(_server).timeout(const Duration(seconds: 5));
    await f.get(_server).timeout(const Duration(seconds: 5));
    expect(loaded, ['b', 'b']);
    expect(slow.searched, 1);
  });

  test('a source that blocks this device is asked again after a rest, not '
      'for each cover (bcf6a474)', () async {
    final s = _Source(error: StateError('a.to blocks this network'));
    final f = finder({'s': s});
    for (var i = 0; i < 3; i++) {
      await expectLater(f.get(_server), throwsStateError);
    }
    expect(s.asked, 1);
    now = now.add(CoverFinder.rest);
    s
      ..error = null
      ..cover = _ext;
    await f.get(_server);
    expect(s.asked, 2);
    expect(loaded, [_ext]);
  });

  test("a page that is no image is not a cover, but the browse grid's bytes "
      'pass through', () async {
    parked.addAll([_site, 'https://a/2.jpg']);
    names.series = [_series('My Manga', 'yes')];
    final own = _Source(cover: 'https://a/2.jpg');
    final f = finder({'s': own}, url: _site);
    expect(await f.get(_site), onePixelPng);
    expect(loaded, [_site, 'https://a/2.jpg', 'yes']);
    // In no library entry: nothing to ask.
    parked.add('https://b/1.jpg');
    expect(await f.get('https://b/1.jpg'), hasLength(4));
    names.series = [];
    await expectLater(
      finder({'s': _Source(), 'o': _Source()}).get(_server),
      throwsStateError,
    );
  });
}
