import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/http_kartka.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/state/reader_session.dart';
import 'package:kartka/sources/suwayomi/suwayomi_client.dart';
import 'package:kartka/sources/suwayomi/suwayomi_mappers.dart';
import 'package:kartka/sources/suwayomi/suwayomi_settings.dart';
import 'package:kartka/sources/suwayomi/suwayomi_source.dart';

import '../../sources/suwayomi/fakes.dart';

const _manga = '/manga/cfef125c-7ca2-4c58-a5e8-e695a1ec9226';
const _chapter = '/chapter/a920779b-af51-4ea3-8871-365eb58bf7af';

/// A Suwayomi server on a real socket, answering the recorded fixtures:
/// chapter list refreshes (`KartkaChapters`, the site's 1-15 s) take
/// [refresh], the page list [pages] and comes back with [pageCount] pages.
class _Stub {
  new _(this._server);

  static Future<_Stub> start() async =>
      _Stub._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0)).._serve();

  final HttpServer _server;
  Duration refresh = Duration.zero;
  Duration pages = Duration.zero;
  int? pageCount;

  /// When the page list request came in and when it was answered, from
  /// [clock]'s start.
  Duration? pagesIn;

  /// See [pagesIn].
  Duration? pagesOut;
  final clock = Stopwatch()..start();

  SuwayomiSettings get settings => SuwayomiSettings(
    serverUrl: 'http://127.0.0.1:${_server.port}/',
    username: 'kartka',
    password: 'fixture',
  );

  void _serve() => _server.listen((r) async {
    if (r.method == 'GET') {
      // A page image.
      r.response.headers.contentType = ContentType('image', 'png');
      r.response.add(Uint8List(2048));
      await r.response.close();
      return;
    }
    final op = (jsonDecode(
      await utf8.decoder.bind(r).join(),
    ) as Map<String, Object?>)['operationName'];
    Object? body;
    switch (op) {
      case 'KartkaMangaId':
        body = fixture('manga_id')['response'];
      case 'KartkaChapterId':
        body = fixture('chapter_id')['response'];
      case 'KartkaChapters':
        await Future<void>.delayed(refresh);
        body = fixture('chapters')['response'];
      case 'KartkaPages':
        pagesIn = clock.elapsed;
        await Future<void>.delayed(pages);
        final all = fixture('pages')['response']! as Map<String, Object?>;
        final list =
            ((all['data']! as Map<String, Object?>)['fetchChapterPages']!
                    as Map<String, Object?>)['pages']!
                as List<Object?>;
        body = {
          'data': {
            'fetchChapterPages': {
              'pages': list.take(pageCount ?? list.length).toList(),
            },
          },
        };
        pagesOut = clock.elapsed;
      default:
        r.response.statusCode = 599;
    }
    r.response.write(jsonEncode(body));
    await r.response.close();
  });

  Future<void> close() => _server.close(force: true);
}

/// One open on the stub, timed stage by stage.
class _Open {
  new(this.stub) {
    final http = DirectKartkaHttp(IOClient(HttpClient()));
    client = SuwayomiClient(http: http, settings: () => stub.settings);
    source = SuwayomiSource(
      info: const SuwayomiSourceInfo(
        serverId: mangadexEn,
        ref: SourceRef(
          id: 'suwayomi:$mangadexEn',
          name: 'MangaDex',
          lang: 'en',
          origin: SourceOrigin.suwayomi,
        ),
        supportsLatest: true,
      ),
      client: client,
      settings: () => stub.settings,
    );
    session = ReaderSession(
      sourceId: source.ref.id,
      mangaUrl: _manga,
      chapterUrl: _chapter,
      deps: ReaderDeps(
        findSource: (id) async => id == source.ref.id ? source : null,
        prefs: ReaderPrefs(MemoryKeyValueStore()),
        pageLists: cache,
        diagnostics: diagnostics,
        loadImage: (page) async {
          final start = stub.clock.elapsed;
          final r = await http.get(Uri.parse(page.imageUrl));
          if (page.index == 0) {
            imageIn = start;
            imageOut = stub.clock.elapsed;
            firstImage.complete();
          }
          return r.bodyBytes;
        },
      ),
    );
  }

  final _Stub stub;
  late final SuwayomiClient client;
  late final SuwayomiSource source;
  late final ReaderSession session;
  final cache = PageListCache(MemoryKeyValueStore());
  final diagnostics = DiagnosticsLog(MemoryBlobStore());
  final firstImage = Completer<void>();

  /// From the stub's clock: the tap, the open ready (where the probe
  /// judges it), page 1's request and its bytes in.
  Duration? tapped;
  Duration? ready;
  Duration? imageIn;
  Duration? imageOut;

  /// Opens the chapter as a tap does and waits for page 1's bytes.
  Future<void> run() async {
    tapped = stub.clock.elapsed;
    await session.open();
    ready = stub.clock.elapsed;
    if (session.phase == ReaderPhase.ready && stub.pageCount != 0) {
      await firstImage.future;
    }
  }

  Future<List<String>> probes() async => [
    for (final e in await diagnostics.entries())
      if (e.kind == 'reader.open') e.error,
  ];

  /// Milliseconds from the tap: page list asked and answered (server
  /// side), the open ready (the probe's verdict), page 1's bytes in.
  String timings() {
    String ms(Duration? d) =>
        d == null ? '-' : '${(d - tapped!).inMilliseconds} ms';
    return 'page list asked ${ms(stub.pagesIn)}, answered ${ms(stub.pagesOut)}'
        ' | ready (probe) ${ms(ready)}'
        ' | page 1 asked ${ms(imageIn)}, in ${ms(imageOut)}';
  }
}

/// reader.open -> ReaderProbe -> Suwayomi pages, against a stubbed server
/// on a real socket (a78ae301, 6bb3e5b5): the open's page list must not
/// wait behind the client's queue, and tap to page 1 stays under 1 s.
void main() {
  late _Stub stub;
  setUp(() async => stub = await _Stub.start());
  tearDown(() => stub.close());

  test('a page list warmed behind 3 slow refreshes: the open lifts it, '
      'no "open waited on pages", page 1 under 1 s', () async {
    stub.refresh = const Duration(milliseconds: 1500);
    final o = _Open(stub);
    // A cold start's chapter list refreshes fill the client's 3 slots.
    final refreshes = [for (var i = 0; i < 3; i++) o.source.chapters(_manga)];
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // The Updates sheet warms the chapter a tap most likely opens.
    o.cache.warm(o.source, _chapter);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await o.run();
    // ignore: avoid_print -- the measured stages are the test's record
    print('queued warm: ${o.timings()}');
    expect(o.session.phase, ReaderPhase.ready);
    expect(await o.probes(), isEmpty);
    expect(o.imageOut! - o.tapped!, lessThan(const Duration(seconds: 1)));
    o.session.dispose();
    // They would ask the closed stub again, in the middle of a later test.
    await Future.wait(refreshes);
  });

  test('a cold open, nothing queued: page 1 under 1 s', () async {
    stub.pages = const Duration(milliseconds: 120);
    final o = _Open(stub);
    await o.run();
    // ignore: avoid_print -- the measured stages are the test's record
    print('cold open: ${o.timings()}');
    expect(await o.probes(), isEmpty);
    expect(o.imageOut! - o.tapped!, lessThan(const Duration(seconds: 1)));
    o.session.dispose();
  });

  test('an empty page list opens at once and says why', () async {
    stub.pageCount = 0;
    final o = _Open(stub);
    await o.run();
    // ignore: avoid_print -- the measured stages are the test's record
    print('empty list: ${o.timings()}');
    expect(o.session.phase, ReaderPhase.ready);
    expect(await o.probes(), [
      'ReaderLoadException: ReaderProbe: ${o.source.ref.id} listed no pages',
    ]);
    expect(o.ready! - o.tapped!, lessThan(const Duration(seconds: 1)));
    o.session.dispose();
  });
}
