import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/open_check/manga_opener.dart';

import '../migration/fakes.dart';
import '../reader/support/fakes.dart' show FakeDownloads;
import '../sources/local/zip_builder.dart' show tinyPng;
import '../support/fake_stand_in.dart';

final _entry = LibraryEntry(
  key: 'own|m',
  sourceId: 'own',
  mangaUrl: 'm',
  title: 'One',
  addedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// A source with the entry's three chapters, `m/1` to `m/3`, newest first.
class _Source extends ScriptedSource {
  new(super.id) {
    chapterLists['m'] = chaptersOf('m', [3, 2, 1]);
  }

  Exception? blocked;
  bool empty = false;

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    if (blocked case final e?) throw e;
    if (empty) return const [];
    return [PageRef(index: 0, imageUrl: 'https://${ref.id}.test/$chapterUrl')];
  }
}

void main() {
  late _Source own;
  late Map<String, _Source> installed;
  late DupeFacts? facts;
  late ReadingProgress? progress;
  late Uint8List image;
  late FakeStandIns standIns;
  String? refused;
  late FakeDownloads downloads;

  setUp(() {
    own = _Source('own');
    installed = {'own': own};
    facts = null;
    progress = null;
    image = tinyPng;
    standIns = FakeStandIns();
    refused = null;
    downloads = FakeDownloads();
  });

  Future<Opened> open({bool newest = false}) => MangaOpener(
    findSource: (id) async => installed[id],
    stored: (_) async => facts,
    progress: (_) async => progress,
    downloads: downloads,
    standIns: standIns,
    loadImage: (p) async => p.imageUrl.startsWith('https://$refused')
        ? throw const FakeBlock()
        : image,
  ).open(_entry, newest: newest);

  Matcher failsAt(OpenStage stage, {String? chapter, String? says}) => throwsA(
    isA<OpenFailure>()
        .having((e) => e.stage, 'stage', stage)
        .having((e) => e.chapterUrl, 'chapterUrl', chapter)
        .having((e) => '$e', 'text', contains(says ?? '')),
  );

  test('opens the first unread chapter of the stored list', () async {
    own.chaptersError = StateError('must not be asked');
    facts = (
      details: null,
      chapters: chaptersOf('m', [3, 2, 1]),
      readUrls: {'m/1'},
    );
    expect(await open(), (
      chapterUrl: 'm/2',
      pages: 1,
      standIn: false,
      offline: false,
      host: 'own.test',
      note: null,
    ));
  });

  test(
    'the saved position goes first; newest opens the last chapter',
    () async {
      progress = ReadingProgress(
        key: _entry.key,
        chapterUrl: 'm/2',
        chapterNumber: 2,
        page: 0,
        readAt: DateTime.utc(2026),
      );
      expect((await open()).chapterUrl, 'm/2');
      expect((await open(newest: true)).chapterUrl, 'm/3');
    },
  );

  test('a position on a Flash animation goes on from there', () async {
    facts = (
      details: null,
      chapters: chaptersOf('m', [3, 2, 1]),
      readUrls: {'m/1', 'm/2', 'm/3'},
    );
    progress = ReadingProgress(
      key: _entry.key,
      chapterUrl: 'm/4.swf',
      chapterNumber: 4,
      page: 0,
      readAt: DateTime.utc(2026),
    );
    expect((await open()).chapterUrl, 'm/3');
  });

  test('a blocked source: the stand-in counts, without one it fails', () async {
    own.blocked = const FakeBlock();
    await expectLater(
      open(),
      failsAt(OpenStage.pages, chapter: 'm/1', says: 'blocks this network'),
    );
    standIns.why = 'other: not the chapter';
    await expectLater(
      open(),
      throwsA(
        isA<OpenFailure>().having(
          (e) => e.elsewhere,
          'elsewhere',
          'other: not the chapter',
        ),
      ),
    );
    standIns.other = _Source('other');
    final got = await open();
    expect((got.standIn, got.host), (true, 'other.test'));
  });

  test('a source whose images are refused is left, or that is it', () async {
    refused = 'own.test';
    standIns.why = 'other: not the chapter';
    await expectLater(
      open(),
      failsAt(OpenStage.image, chapter: 'm/1', says: 'blocks this network'),
    );
    standIns.other = _Source('other');
    final got = await open();
    expect((got.standIn, got.host), (true, 'other.test'));
  });

  test('no source installed: the saved position opens elsewhere', () async {
    installed.clear();
    progress = ReadingProgress(
      key: _entry.key,
      chapterUrl: 'm/2',
      chapterNumber: 2,
      page: 0,
      readAt: DateTime.utc(2026),
    );
    await expectLater(
      open(),
      failsAt(OpenStage.pages, chapter: 'm/2', says: 'not available'),
    );
    standIns.other = _Source('other');
    expect((await open()).host, 'other.test');
  });

  test('a downloaded chapter opens with no source', () async {
    installed.clear();
    facts = (details: null, chapters: chaptersOf('m', [1]), readUrls: {});
    downloads = FakeDownloads({
      'm/1': [const PageRef(index: 0, imageUrl: 'kartka-blob://pages/0')],
    });
    expect((await open()).offline, isTrue);
  });

  test('each step names itself when it fails', () async {
    own.chaptersError = StateError('list down');
    await expectLater(open(), failsAt(OpenStage.list, says: 'list down'));
    installed.clear();
    await expectLater(open(), failsAt(OpenStage.list, says: 'not available'));
    installed['own'] = own
      ..chaptersError = null
      ..chapterLists['m'] = const [];
    await expectLater(open(), failsAt(OpenStage.chapter));
    own.chapterLists['m'] = chaptersOf('m', [1]);
    own.empty = true;
    await expectLater(
      open(),
      failsAt(OpenStage.pages, chapter: 'm/1', says: 'no pages'),
    );
    own.empty = false;
    image = Uint8List.fromList('<html>blocked</html>'.codeUnits);
    await expectLater(open(), failsAt(OpenStage.image, chapter: 'm/1'));
  });
}
