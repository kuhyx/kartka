import 'dart:async';
import 'dart:typed_data';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/reader/platform/reader_system.dart';

/// A source serving fixed chapters and pages.
class FakeSource implements MangaSource {
  new({
    this.id = 'fake',
    this.chapterList = const [],
    this.pageMap = const {},
    this.failChapters = false,
  });

  final String id;
  final List<ChapterInfo> chapterList;
  final Map<String, List<PageRef>> pageMap;
  final bool failChapters;
  final List<String> pageCalls = [];

  @override
  SourceRef get ref =>
      SourceRef(id: id, name: 'Fake', lang: 'en', origin: SourceOrigin.native);

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    if (failChapters) throw StateError('offline');
    return chapterList;
  }

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    pageCalls.add(chapterUrl);
    final pages = pageMap[chapterUrl];
    if (pages == null) throw StateError('no pages for $chapterUrl');
    return pages;
  }

  @override
  Future<MangaDetails> details(String mangaUrl) => throw UnimplementedError();

  @override
  Future<SearchPage> latest(int page) => throw UnimplementedError();

  @override
  Future<SearchPage> popular(int page) => throw UnimplementedError();

  @override
  Future<SearchPage> search(String query, int page) =>
      throw UnimplementedError();
}

/// Records every progress write.
class FakeProgress implements ProgressRepository {
  new({this.initial});

  final ReadingProgress? initial;
  final List<ReadingProgress> recorded = [];
  final List<String> markedRead = [];

  @override
  Stream<ReadingProgress?> watch(MangaKey key) => Stream.value(initial);

  @override
  Future<void> record(ReadingProgress p) async => recorded.add(p);

  @override
  Future<void> markRead(MangaKey key, String chapterUrl) async =>
      markedRead.add(chapterUrl);

  @override
  Future<void> markReadMany(MangaKey key, Iterable<String> chapterUrls) async =>
      markedRead.addAll(chapterUrls);

  @override
  Future<void> markUnread(MangaKey key, String chapterUrl) async {}

  @override
  Stream<Set<String>> readChapters(MangaKey key) => Stream.value({});

  @override
  Stream<Map<String, bool>> readMarks(MangaKey key) => Stream.value({});
}

/// Serves offline pages for the chapters in [offline].
class FakeDownloads implements DownloadRepository {
  new([this.offline = const {}, this.chapters = const []]);

  final Map<String, List<PageRef>> offline;
  final List<ChapterInfo> chapters;

  @override
  Future<List<ChapterInfo>> downloadedChapters(MangaKey key) async => chapters;

  @override
  Future<void> enqueue(MangaKey key, ChapterInfo chapter) async {}

  @override
  Stream<DownloadState> watch(MangaKey key, String chapterUrl) =>
      const Stream.empty();

  @override
  Future<List<PageRef>?> offlinePages(MangaKey key, String chapterUrl) async =>
      offline[chapterUrl];
}

/// Pages `0..count-1` of [chapter] at fake http URLs.
List<PageRef> fakePages(String chapter, int count) => [
  for (var i = 0; i < count; i++)
    PageRef(
      index: i,
      imageUrl: 'https://img.test$chapter/$i.png',
      headers: const {'Referer': 'https://src.test/'},
    ),
];

/// A 1x1 transparent PNG.
final onePixelPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0B, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0x7A, 0x5E, 0xAB, 0x3F, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// Records wake-lock and fullscreen requests.
class FakeReaderSystem implements ReaderSystem {
  final List<bool> awake = [];
  final List<bool> fullscreen = [];

  /// What the platform reports; null means "cannot tell".
  bool? reported;

  @override
  bool? get isFullscreen => reported;

  @override
  Future<void> keepAwake({required bool on}) async => awake.add(on);

  @override
  Future<void> setFullscreen({required bool on}) async => fullscreen.add(on);

  /// The names and types of saved pictures.
  final List<(String, String)> saved = [];

  /// Thrown by the next saves, when set.
  Object? saveError;

  @override
  Future<String> saveImage(String name, String mime, Uint8List bytes) async {
    if (saveError case final e?) throw e;
    saved.add((name, mime));
    return 'Pictures/Kartka';
  }

  /// The pages asked for in English.
  final List<Uint8List> translated = [];

  /// What the translator answers; a test sets it before it asks.
  Future<Uint8List> Function() english = () async => onePixelPng;

  @override
  Future<Uint8List> translate(Uint8List bytes) {
    translated.add(bytes);
    return english();
  }
}
