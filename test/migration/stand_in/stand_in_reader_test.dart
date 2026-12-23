import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/core/source/stale_chapter_error.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';
import 'package:kartka/migration/stand_in/stand_in_reader.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/sources/mangadex/mangadex_source.dart';

import '../fakes.dart';

const _key = 'fire|/title/one';
const _block = ExtensionRuntimeException(
  'mangafire.to blocks this network (Cloudflare)',
);

class _Stale implements StaleChapterError {
  const new();
}

/// Its chapter list loads once: for the match, not for the chapter.
class _Flaky extends ScriptedSource {
  new(super.id) {
    offerFull(
      'One Two Three',
      'One Two Three',
      '${ref.id}/m',
      authors: ['Ann Author'],
      chapterCount: 3,
    );
  }

  int _lists = 0;

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async => ++_lists > 1
      ? throw StateError('second list')
      : await super.chapters(mangaUrl);
}

/// Its page lists need the manga beside the chapter's url.
class _Addressed extends ScriptedSource implements PageAddressed {
  new(super.id) {
    offerFull(
      'One Two Three',
      'One Two Three',
      '${ref.id}/m',
      authors: ['Ann Author'],
      chapterCount: 3,
    );
  }

  @override
  String pageAddress(String mangaUrl, String chapterUrl) =>
      '$chapterUrl of $mangaUrl';
}

/// A source with [title] under `<id>/m`, chapters 1-3.
ScriptedSource _has(String id, {String title = 'One Two Three'}) =>
    ScriptedSource(id)..offerFull(
      'One Two Three',
      title,
      '$id/m',
      authors: ['Ann Author'],
      chapterCount: 3,
    );

void main() {
  late ScriptedSource fire;
  late List<ScriptedSource> others;
  late MemoryKeyValueStore kv;
  late DateTime clock;
  late List<String> asked;
  Object? ownError;
  double? savedNumber;
  late bool lookupDown;

  /// Page lists that are not the five pages of [ScriptedSource].
  late Map<String, FutureOr<List<PageRef>> Function()> answers;

  Future<List<PageRef>> fetch(MangaSource source, String url) async {
    asked.add('${source.ref.id} $url');
    if (source.ref.id == 'fire' && ownError != null) throw ownError!;
    return await answers[url]?.call() ?? await source.pages(url);
  }

  StandInReader reader({bool inLibrary = true}) => StandInReader(
    targets: (_) async => others,
    entryOf: (key) async => inLibrary
        ? LibraryEntry(
            key: key,
            sourceId: 'fire',
            mangaUrl: '/title/one',
            title: 'One Two Three',
            addedAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          )
        : null,
    stored: (_) async => (
      details: const MangaDetails(
        sourceId: 'fire',
        url: '/title/one',
        title: 'One Two Three',
        authors: ['Ann Author'],
      ),
      chapters: chaptersOf('/own', [3, 2, 1]),
      readUrls: const <String>{},
    ),
    known: (_) async => lookupDown ? throw StateError('store down') : null,
    numberOf: (_, _) async => savedNumber,
    kv: kv,
    finder: StandInFinder(hedge: const Duration(milliseconds: 20)),
    limit: const Duration(milliseconds: 400),
    now: () => clock,
  );

  setUp(() {
    fire = ScriptedSource('fire');
    others = [_has('dex')];
    kv = MemoryKeyValueStore();
    clock = DateTime.utc(2026, 12, 23);
    asked = [];
    answers = {};
    ownError = _block;
    savedNumber = null;
    lookupDown = false;
  });

  test('a source that answers is read itself', () async {
    ownError = null;
    var searched = false;
    final pages = await reader().pages(
      _key,
      fire,
      '/own/2',
      fetch,
      onStandIn: () => searched = true,
    );
    expect(pages.first.imageUrl, '/own/2#0');
    expect(searched, isFalse);
    expect(others.single.searched, isEmpty);
  });

  test('own source and stand-in are told which manga it is of', () async {
    fire = _Addressed('fire');
    others = [_Addressed('dex')];
    await reader().pages(_key, fire, '/own/2', fetch);
    expect(asked, ['fire /own/2 of /title/one', 'dex dex/m/2 of dex/m']);
  });

  test('a blocked chapter comes from another source by its number', () async {
    final r = reader();
    var searched = false;
    final pages = await r.pages(
      _key,
      fire,
      '/own/2',
      fetch,
      onStandIn: () => searched = true,
    );
    expect(pages.map((p) => p.imageUrl), contains('dex/m/2#0'));
    expect(searched, isTrue);
    expect(r.blocked('fire'), isTrue);

    // Resting: the next chapter does not wait for the refusal, nor search.
    asked.clear();
    others.single.searched.clear();
    await r.pages(_key, fire, '/own/3', fetch);
    expect(asked, ['dex dex/m/3']);
    expect(others.single.searched, isEmpty);

    // A new app run knows the manga there without a search.
    await reader().pages(_key, fire, '/own/1', fetch);
    expect(others.single.searched, isEmpty);

    // Retry, and half an hour later any open, asks the source itself.
    ownError = null;
    asked.clear();
    await r.pages(_key, fire, '/own/1', fetch, fresh: true);
    expect(asked, ['fire /own/1']);
    expect(r.blocked('fire'), isFalse);
    ownError = _block;
    await r.pages(_key, fire, '/own/1', fetch);
    expect(r.blocked('fire'), isTrue);
    clock = clock.add(StandInReader.rest);
    expect(r.blocked('fire'), isFalse);
  });

  test('a manga outside the library is searched by its details', () async {
    final pages = await reader(inLibrary: false)
        .pages(_key, fire, '/own/2', fetch);
    expect(pages.first.imageUrl, 'dex/m/2#0');
  });

  test('any other error is the source’s own answer', () async {
    ownError = StateError('broken');
    await expectLater(
      reader().pages(_key, fire, '/own/2', fetch),
      throwsStateError,
    );
    expect(others.single.searched, isEmpty);
  });

  test('a renamed chapter whose list is blocked is a block', () async {
    // MangaFire's extension refuses the old web paths before it asks the
    // site, so the first the block is met is the list (bcf6a474).
    ownError = const _Stale();
    await expectLater(
      reader().pages(_key, fire, '/own/2', fetch),
      throwsA(isA<_Stale>()),
      reason: 'the list loads: the reader takes the new URL from it',
    );
    fire.chaptersError = _block;
    final r = reader();
    final pages = await r.pages(_key, fire, '/own/2', fetch);
    expect(pages.first.imageUrl, 'dex/m/2#0');
    expect(r.blocked('fire'), isTrue);
  });

  test('without a sure match the block is the error', () async {
    others = [
      _has('other', title: 'Another Story Entirely'),
      _has('short')..chapterLists['short/m'] = chaptersOf('short/m', [1]),
      _has('down')..searchError = StateError('down'),
    ];
    final r = reader();
    expect(r.whyNone(_key), isNull);
    await expectLater(
      r.pages(_key, fire, '/own/2', fetch),
      throwsA(same(_block)),
    );
    expect(
      r.whyNone(_key)!.split('\n'),
      unorderedEquals([
        contains('other=empty'),
        'short: not the chapter 1 2 3 -> 2.0, in "One Two Three" 1',
        contains('down=failed'),
      ]),
    );
    // One that never answers does not hold the open past the limit.
    others = [_has('hangs')..gate = Completer<void>()];
    await expectLater(
      r.pages(_key, fire, '/own/2', fetch),
      throwsA(same(_block)),
    );
    expect(r.whyNone(_key), 'no answer in 0 s');
    others = [_has('dex')];
    await r.pages(_key, fire, '/own/2', fetch);
    expect(r.whyNone(_key), isNull);
  });

  test('why none: blocked, no pages, a list or a lookup that failed', () async {
    others = [_has('blocks'), _has('bare'), _has('good')];
    answers['blocks/m/2'] = () => throw _block;
    answers['bare/m/2'] = () => const [];
    final r = reader();
    await r.pages(_key, fire, '/own/2', fetch);
    others = others.sublist(0, 2);
    await kv.remove('${StandInReader.prefix}$_key');
    clock = clock.add(StandInReader.listKeep);
    await expectLater(
      r.pages(_key, fire, '/own/2', fetch),
      throwsA(same(_block)),
    );
    expect(r.whyNone(_key)!.split('\n'), ['blocks: $_block', 'bare: no pages']);

    others = [_Flaky('flaky')];
    await expectLater(
      r.pages(_key, fire, '/own/2', fetch),
      throwsA(same(_block)),
    );
    expect(r.whyNone(_key), contains('flaky: Bad state: second list'));

    lookupDown = true;
    await expectLater(
      r.pages(_key, fire, '/own/2', fetch),
      throwsA(same(_block)),
    );
    expect(r.whyNone(_key), contains('store down'));
  });

  test('a chapter taken off the site is read elsewhere', () async {
    final gone = [
      MangadexApiException(
        Uri.parse('https://api.mangadex.org/at-home/server/x'),
        404,
        'Chapter with ID x not found',
      ),
      const ExtensionRuntimeException('HTTP error 404'),
    ];
    for (final error in gone) {
      ownError = error;
      final r = reader();
      final pages = await r.pages(_key, fire, '/own/2', fetch);
      expect(pages.first.imageUrl, 'dex/m/2#0');
      expect(r.blocked('fire'), isFalse, reason: 'its others are there');
    }
  });

  test('a manga whose source is not installed is read elsewhere', () async {
    final r = reader();
    final pages = await r.pages(_key, null, '/own/2', fetch);
    expect(pages.first.imageUrl, 'dex/m/2#0');
    others = [];
    await expectLater(
      reader().pages(_key, null, '/own/3', fetch),
      throwsA(isA<UnknownSourceError>()),
    );
  });

  test('of two versions, the one with the chapter is read', () async {
    others = [
      _has('dex')
        ..offerFull(
          'One Two Three',
          'One Two Three',
          'dex/pre',
          authors: ['Ann Author'],
          chapterCount: 5,
        )
        ..chapterLists['dex/pre'] = chaptersOf('dex/pre', [9, 8, 7, 6, 5]),
    ];
    final pages = await reader().pages(_key, fire, '/own/2', fetch);
    expect(pages.first.imageUrl, 'dex/m/2#0');
  });

  test('a part no source has is the nearest one, and it is said', () async {
    savedNumber = 2.5;
    others = [_has('bare'), _has('dex')];
    answers['bare/m/2'] = () => const [];
    final r = reader();
    final notes = <String>[];
    final pages = await r.pages(_key, fire, '/old/x', fetch, onNear: notes.add);
    expect(pages.first.imageUrl, 'dex/m/2#0');
    expect(notes.single, contains('This is chapter 2 from'));
    expect(r.whyNone(_key), isNull);
    // Found again next time, not kept as the manga's stand-in for good.
    expect(await kv.get('${StandInReader.prefix}$_key'), isNull);

    // A download has nobody to tell: it fails.
    await expectLater(
      r.pages(_key, fire, '/old/x', fetch),
      throwsA(same(_block)),
    );
    // The chapter itself, where a source has it, comes without a word.
    notes.clear();
    savedNumber = 2;
    await r.pages(_key, fire, '/old/x', fetch, onNear: notes.add);
    expect(notes, isEmpty);
  });

  test('an address of an older list uses the saved number', () async {
    savedNumber = 3;
    final pages = await reader().pages(_key, fire, '6xy149', fetch);
    expect(pages.first.imageUrl, 'dex/m/3#0');
  });

  test('a source with no pages, or blocked too, gives way', () async {
    others = [_has('empty'), _has('blocks'), _has('good')];
    answers['empty/m/2'] = () => const [];
    answers['blocks/m/2'] = () => throw _block;
    final r = reader();
    final pages = await r.pages(_key, fire, '/own/2', fetch);
    expect(pages.first.imageUrl, 'good/m/2#0');
    expect(r.blocked('blocks'), isTrue);
    expect(r.blocked('empty'), isFalse);
  });

  test('a busy source is not waited for: the next one is asked', () async {
    others = [_has('busy')..gate = Completer<void>(), _has('good')];
    final pages = await reader().pages(_key, fire, '/own/2', fetch);
    expect(pages.first.imageUrl, 'good/m/2#0');
  });

  test('a call cancelled for the page on screen is passed on', () async {
    const cancelled = ExtensionCallCancelled();
    others = [_has('dex')..searchError = cancelled];
    await expectLater(
      reader().pages(_key, fire, '/own/2', fetch),
      throwsA(same(cancelled)),
    );
    others = [_has('dex')];
    answers['dex/m/2'] = () => throw cancelled;
    await expectLater(
      reader().pages(_key, fire, '/own/2', fetch),
      throwsA(same(cancelled)),
    );
  });

  test('a chapter is matched by number, or as the only one', () {
    final list = chaptersOf('/x', [2, 1]);
    const shot = ChapterInfo(url: '/own/a', name: 'Oneshot');
    expect(sameChapter('/own/a', [shot], [list.first]), ['/x/2']);
    expect(sameChapter('/own/a', [shot], list), isEmpty);
    expect(sameChapter('/read/chapter-1', const [], list), ['/x/1']);
    expect(sameChapter('/read/77', const [], list), isEmpty);
    expect(sameChapter('/read/77', const [], list, number: 2), ['/x/2']);
    // A one-shot is chapter 0 or 1 at one site and has no number at another.
    const extra = ChapterInfo(url: '/x/b', name: 'Oneshot');
    expect(sameChapter('/r/chapter-0', const [], [...list, extra]), ['/x/b']);
    expect(sameChapter('/r/chapter-1', const [], [extra]), ['/x/b']);
    expect(sameChapter('/r/chapter-2', const [], [extra]), isEmpty);
    // Its url here may be of an older form than the stored list's.
    expect(sameChapter('/r/chapter-0', [shot], [list.last]), ['/x/1']);
    expect(sameChapter('/r/chapter-0', [shot], [list.first]), isEmpty);
    expect(
      sameChapter('/r/chapter-1', const [], [list.first, extra]),
      isEmpty,
      reason: 'the unnumbered one may be an extra',
    );
    expect(sameChapter('/r/chapter-0', const [], [extra, extra]), isEmpty);
  });
}
