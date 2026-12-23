import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/open_check/manga_opener.dart';
import 'package:kartka/open_check/open_check.dart';
import 'package:kartka/platform/memory/memory_stores.dart';

LibraryEntry _entry(String url) => LibraryEntry(
  key: 'own|$url',
  sourceId: 'own',
  mangaUrl: url,
  title: 'Manga $url',
  addedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  late MemoryBlobStore files;
  late List<String> opened;
  late Map<String, List<Exception>> errors;
  late Completer<void>? gate;
  late Completer<bool>? screen;
  late int most;

  setUp(() {
    files = MemoryBlobStore();
    opened = [];
    errors = {};
    gate = null;
    screen = null;
    most = 0;
  });

  Future<void> put(String key, String text) =>
      files.put(key, utf8.encode(text));

  Future<List<Object?>> report() async => [
    for (final l in const LineSplitter().convert(
      utf8.decode((await files.get(OpenCheck.reportKey))!),
    ))
      jsonDecode(l),
  ];

  Future<void> run({Duration limit = const Duration(minutes: 1)}) {
    var running = 0;
    return OpenCheck(
      files: files,
      library: () async => ['a', 'b', 'c', 'd', 'e'].map(_entry).toList(),
      limit: limit,
      sleep: (_) async {},
      onScreen: () => screen?.future ?? Future.syncValue(false),
      open: (entry, {newest = false}) async {
        opened.add(newest ? '${entry.mangaUrl} newest' : entry.mangaUrl);
        running++;
        if (running > most) most = running;
        await Future<void>.delayed(Duration.zero);
        await gate?.future;
        running--;
        final left = errors[entry.mangaUrl] ?? [];
        if (left.isNotEmpty) throw left.removeAt(0);
        return (
          chapterUrl: '${entry.mangaUrl}/1',
          pages: 4,
          standIn: entry.mangaUrl == 'b',
          offline: entry.mangaUrl == 'c',
          host: 'own.test',
          note: 'part 1',
        );
      },
    ).start();
  }

  test('without a request nothing opens', () async {
    await run();
    expect(opened, isEmpty);
    expect(await files.get(OpenCheck.reportKey), isNull);
  });

  test('every manga opens once, at most three at a time', () async {
    await put(OpenCheck.requestKey, '{"id":"1"}');
    await run();
    expect(opened, ['a', 'b', 'c', 'd', 'e']);
    expect(most, 3);
    final lines = await report();
    expect(lines.first, {'id': '1', 'total': 5});
    expect(lines.last, {'done': true});
    expect(
      lines,
      contains(
        allOf(
          containsPair('key', 'own|b'),
          containsPair('title', 'Manga b'),
          containsPair('standIn', true),
          containsPair('note', 'part 1'),
          containsPair('chapter', 'b/1'),
          isNot(contains('stage')),
        ),
      ),
    );
    expect(await files.get(OpenCheck.requestKey), isNull);
  });

  test('a failed manga goes once more at the end', () async {
    await put(OpenCheck.requestKey, '{"id":"1"}');
    errors = {
      'a': [const OpenFailure(OpenStage.image, 'dropped', chapterUrl: 'a/1')],
      'b': [
        Exception('https://x.test/?key=1'),
        const OpenFailure(OpenStage.pages, 'still', elsewhere: 'dex: none'),
      ],
    };
    await run();
    expect(opened, ['a', 'b', 'c', 'd', 'e', 'a', 'b']);
    final lines = (await report()).cast<Map<String, Object?>>();
    Iterable<Object?> of(String key, String field) =>
        lines.where((l) => l['key'] == key).map((l) => l[field]);
    expect(of('own|a', 'stage'), ['image', null]);
    expect(of('own|b', 'stage'), ['open', 'pages']);
    expect(of('own|b', 'elsewhere'), [null, 'dex: none']);
    expect(of('own|b', 'try'), [1, 2]);
    expect(of('own|b', 'error').first, isNot(contains('key=1')));
  });

  test(
    'off screen the run waits, and a manga that failed then goes again',
    () async {
      await put(OpenCheck.requestKey, '{"id":"1","keys":["own|a","own|b"]}');
      errors = {
        'a': [Exception('no network')],
      };
      gate = Completer();
      final done = run();
      await pumpEventQueue();
      expect(opened, ['a', 'b']);
      screen = Completer();
      gate!.complete();
      await pumpEventQueue();
      expect(opened, ['a', 'b']);
      expect(await report(), hasLength(2));
      final back = screen!;
      screen = null;
      back.complete(true);
      await done;
      expect(opened, ['a', 'b', 'a']);
      final lines = (await report()).cast<Map<String, Object?>>();
      expect(lines.where((l) => l.containsKey('stage')), isEmpty);
      expect(lines, hasLength(4));
    },
  );

  test('with the network kept open the run needs no screen', () async {
    await put(OpenCheck.requestKey, '{"id":"1","offScreen":true}');
    errors = {
      'a': [Exception('dropped')],
    };
    screen = Completer();
    await run();
    expect(opened, ['a', 'b', 'c', 'd', 'e', 'a']);
    expect((await report()).last, {'done': true});
  });

  test('keys and newest narrow the run', () async {
    await put(
      OpenCheck.requestKey,
      '{"id":"1","newest":true,"keys":["own|c","own|gone"]}',
    );
    await run();
    expect(opened, ['c newest']);
    expect((await report()).first, {'id': '1', 'total': 1});
  });

  test('a manga that never answers fails at the limit', () async {
    await put(OpenCheck.requestKey, '{"id":"1","keys":["own|a"]}');
    gate = Completer();
    await run(limit: const Duration(milliseconds: 5));
    expect((await report())[1], containsPair('stage', 'open'));
    gate!.complete();
  });

  test('a killed run goes on; a finished or broken one does not', () async {
    await put(OpenCheck.requestKey, '{"id":"1"}');
    await put(
      OpenCheck.reportKey,
      '{"id":"1","total":5}\n{"key":"own|a","try":1}\n'
      '{"key":"own|b","try":1,"stage":"pages"}\n{"key":"ow',
    );
    await run();
    expect(opened, ['c', 'd', 'e', 'b']);

    // The app could not remove the request: the report says it is done.
    await put(OpenCheck.requestKey, '{"id":"1"}');
    opened.clear();
    await run();
    expect(opened, isEmpty);

    await put(OpenCheck.requestKey, 'not json');
    await run();
    expect(opened, isEmpty);

    await put(OpenCheck.requestKey, '{"id":"2","keys":["own|a"]}');
    await run();
    expect(opened, ['a']);
    expect((await report()).first, {'id': '2', 'total': 1});
  });
}
