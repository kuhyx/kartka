import 'dart:async';
import 'dart:typed_data';

import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/logic/shown_page_wait.dart';
import 'package:kartka/reader/state/reader_deps.dart';
import 'package:kartka/reader/state/reader_session.dart';

import '../../support/fake_stand_in.dart';
import '../support/fakes.dart';

/// Chapters 1-3, newest first.
const sessionChapters = [
  ChapterInfo(url: '/c/3', name: 'Ch. 3', number: 3),
  ChapterInfo(url: '/c/2', name: 'Ch. 2', number: 2),
  ChapterInfo(url: '/c/1', name: 'Ch. 1', number: 1),
];

/// Builds sessions on chapter 2 of a fake manga and records what they do.
class SessionFixture {
  FakeProgress progress = FakeProgress();
  final List<String> fetched = [];

  /// Page loads made as a look-ahead (`runAsAhead`), by URL.
  final List<String> fetchedAhead = [];

  /// When set, look-ahead loads wait for it: the source's limiter serving
  /// the shown page's calls first.
  Completer<void>? aheadGate;

  /// When set, every page image load throws it.
  Object? imageError;

  /// When set, every image under this URL is refused ([FakeBlock]).
  String? refused;

  /// Page images (by URL) whose next load throws, once.
  final Set<String> failOnce = {};

  /// Page images (by URL) that load only once their completer completes.
  final Map<String, Completer<void>> imageGates = {};
  ReaderPrefs prefs = ReaderPrefs(MemoryKeyValueStore());
  final MemoryBlobStore diagnosticsStore = MemoryBlobStore();
  late final DiagnosticsLog diagnostics = DiagnosticsLog(diagnosticsStore);

  /// When set, every page image load waits for it first (a limiter sandbox).
  Future<void> Function()? imageWait;

  /// The clock the session reads; tests advance it to make a step slow.
  DateTime clock = DateTime.utc(2026, 10, 24);

  ReaderSession make({
    FakeSource? source,
    FakeDownloads? downloads,
    ReadingProgress? saved,
    String chapter = '/c/2',
    bool startAtEnd = false,
    Duration advanceTimeout = const Duration(seconds: 30),
    PageListCache? pageLists,
    bool fresh = false,
    Future<MangaSource?> Function(String id)? findSource,
    StoredChapterLists? stored,
    PageStart? Function(PageRef page)? imageStarted,
    ShownPageWait? shownPages,
    StandInPages? standIns,
  }) {
    progress = FakeProgress(initial: saved);
    final src =
        source ??
        FakeSource(
          chapterList: sessionChapters,
          pageMap: {'/c/2': fakePages('/c/2', 5)},
        );

    return ReaderSession(
      sourceId: 'fake',
      mangaUrl: '/m/1',
      chapterUrl: chapter,
      startAtEnd: startAtEnd,
      fresh: fresh,
      deps: ReaderDeps(
        pageLists: pageLists,
        standIns: standIns,
        storedChapters: stored,
        imageStarted: imageStarted,
        shownPages: shownPages,
        diagnostics: diagnostics,
        advanceTimeout: advanceTimeout,
        findSource: findSource ?? (id) async => id == src.id ? src : null,
        progress: progress,
        downloads: downloads,
        prefs: prefs,
        loadImage: (p) async {
          fetched.add(p.imageUrl);
          if (isAheadCall) {
            fetchedAhead.add(p.imageUrl);
            await aheadGate?.future;
          }
          await imageWait?.call();
          await imageGates[p.imageUrl]?.future;
          if (imageError case final e?) throw e;
          if (refused case final r? when p.imageUrl.startsWith(r)) {
            throw const FakeBlock();
          }
          if (failOnce.remove(p.imageUrl)) throw StateError('once');
          return Uint8List(1);
        },
        now: () => clock,
      ),
    );
  }
}
