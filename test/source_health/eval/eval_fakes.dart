import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/source_health/eval/eval_gate.dart';
import 'package:kartka/source_health/eval/eval_titles.dart';
import 'package:kartka/source_health/eval/source_measure.dart';
import 'package:kartka/source_health/model/source_health_record.dart';
import 'package:kartka/sources/device_ext/keiyoushi_index.dart';

/// [n] titles named `Manga number <word>`, each with 10 chapters.
List<EvalTitle> evalTitles(int n) => [
  for (var i = 0; i < n; i++)
    EvalTitle(
      key: 'anilist:$i',
      chapters: 10,
      native: '漫画${_words[i ~/ 10]}${_words[i % 10]}',
      titles: ['${_words[i ~/ 10]} manga ${_words[i % 10]}'],
    ),
];

const _words = [
  'zero', 'one', 'two', 'three', 'four', //
  'five', 'six', 'seven', 'eight', 'nine',
];

/// A record that only names a source.
SourceHealthRecord named(
  String id, {
  String origin = 'suwayomi',
  String lang = 'en',
  String? pkg = 'pkg.a',
}) =>
    SourceHealthRecord(id: id, name: id, lang: lang, origin: origin, pkg: pkg);

/// A gate that never holds anything.
EvalGate openGate() => EvalGate(online: () async => true);

/// A measurer without waits; every page image is [width] px wide.
SourceMeasurer quickMeasurer({
  EvalGate? gate,
  int titles = 12,
  int width = 1067,
  DateTime Function() now = DateTime.now,
}) => SourceMeasurer(
  titles: evalTitles(titles),
  gate: gate ?? openGate(),
  imageWidth: (_) async => width,
  gap: Duration.zero,
  now: now,
);

/// A source that has its first [has] titles of [evalTitles], each with
/// [chapterCount] of the 10 chapters.
class EvalSource implements MangaSource {
  /// Creates the source; every call fails with [error] while it is set.
  new({
    String id = 'suwayomi:1',
    this.has = 100,
    this.chapterCount = 10,
    this.error,
    this.pagesError,
  }) : ref = SourceRef(
         id: id,
         name: id,
         lang: 'en',
         origin: SourceOrigin.suwayomi,
       );

  @override
  final SourceRef ref;

  /// How many titles it has.
  final int has;

  /// Chapters of each.
  final int chapterCount;

  /// What every call fails with.
  Exception? error;

  /// What reading a chapter fails with.
  Exception? pagesError;

  /// The searches it got.
  final searches = <String>[];

  void _check() {
    if (error case final e?) throw e;
  }

  @override
  Future<SearchPage> search(String query, int page) async {
    searches.add(query);
    _check();
    return SearchPage(
      items: [
        for (final (i, t) in evalTitles(40).indexed)
          if (i < has && t.titles.first == query)
            MangaSummary(sourceId: ref.id, url: '/m/$i', title: query),
      ],
      hasNext: false,
    );
  }

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    _check();
    return [
      for (var i = 1; i <= chapterCount; i++)
        ChapterInfo(url: '$mangaUrl/$i', name: '$i', number: i.toDouble()),
    ];
  }

  @override
  Future<List<PageRef>> pages(String chapterUrl) async {
    if (pagesError case final e?) throw e;
    _check();
    return [
      for (var i = 0; i < 20; i++)
        PageRef(index: i, imageUrl: 'https://img/$chapterUrl/$i'),
    ];
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A store entry whose sources are [sourceLangs].
RepoExtension storeEntry(String pkg, Map<String, String> sourceLangs) =>
    RepoExtension(
      name: 'Name of $pkg',
      pkg: pkg,
      apkUrl: 'https://store/$pkg.apk',
      iconUrl: '',
      lib: '1.6',
      versionCode: 1,
      versionName: '1.6.1',
      nsfw: false,
      sourceLangs: sourceLangs,
    );
