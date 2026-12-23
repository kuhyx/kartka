import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:kartka/browse/state/chapter_order.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/reader/data/page_source.dart';

/// The step of an open that failed.
enum OpenStage {
  /// No chapter list: neither stored on this device nor from the source.
  list,

  /// The list has no chapter to open.
  chapter,

  /// The chapter's page list.
  pages,

  /// The first page's image.
  image,
}

/// Why a manga does not open.
class OpenFailure implements Exception {
  /// [error] at [stage] of the chapter [chapterUrl].
  const new(this.stage, this.error, {this.chapterUrl, this.elsewhere});

  /// What failed.
  final OpenStage stage;

  /// The error a reader would see.
  final Object error;

  /// The chapter, once it is known.
  final String? chapterUrl;

  /// Why no other source could stand in ([StandInPages.whyNone]).
  final String? elsewhere;

  @override
  String toString() => '$error';
}

/// The first image, [page], failed.
class _ImageFailure extends OpenFailure {
  const new(this.page, Object error, {super.chapterUrl, super.elsewhere})
    : super(OpenStage.image, error);

  final PageRef page;
}

/// A chapter that opened: whether its pages came from a stand-in source or
/// from this device, how many there are, which host serves the first and
/// what the reader says when they are of another part of the chapter.
typedef Opened = ({
  String chapterUrl,
  int pages,
  bool standIn,
  bool offline,
  String host,
  String? note,
});

/// Opens a library manga as a tap on Continue would, without a screen: the
/// chapter list, the chapter to go on with, its page list, its first image.
class MangaOpener {
  /// Opens through the reader's own services.
  const new({
    required this.findSource,
    required this.stored,
    required this.progress,
    required this.downloads,
    required this.standIns,
    required this.loadImage,
    this.decode = decodeHeader,
  });

  /// The installed source with an id, if any.
  final Future<MangaSource?> Function(String id) findSource;

  /// What this device stored of a manga.
  final Future<DupeFacts?> Function(MangaKey key) stored;

  /// The reading position in a manga.
  final Future<ReadingProgress?> Function(MangaKey key) progress;

  /// Downloaded chapters.
  final DownloadRepository? downloads;

  /// Reads a blocked chapter from another source.
  final StandInPages? standIns;

  /// The bytes of a page.
  final Future<Uint8List> Function(PageRef page) loadImage;

  /// Throws unless the bytes are an image.
  final Future<void> Function(Uint8List bytes) decode;

  /// Opens [entry]'s Continue chapter, or its [newest] one. Throws
  /// [OpenFailure].
  Future<Opened> open(LibraryEntry entry, {bool newest = false}) async {
    final source = await findSource(entry.sourceId);
    final facts = await stored(entry.key);
    // The reading position opens without a chapter list, as in the reader.
    final position = newest ? null : await progress(entry.key);
    var url = continueUrl(position, const [], const {});
    if (url == null) {
      final order = readingOrder(
        facts?.chapters ??
            await _step(OpenStage.list, entry.key, null, () {
              if (source == null) throw const ChapterUnavailable();
              return source.chapters(entry.mangaUrl);
            }),
      );
      url = newest
          ? order.lastOrNull?.url
          : continueUrl(position, order, facts?.readUrls ?? const {});
    }
    if (url == null) {
      throw const OpenFailure(OpenStage.chapter, 'the list has no chapters');
    }
    final left = <String>{};
    while (true) {
      try {
        return await _show(entry.key, url, source);
      } on _ImageFailure catch (e) {
        // As the reader does: a source whose images are refused is left.
        final id = standIns?.imageFailed(entry.key, e.page, e.error);
        if (id == null || !left.add(id)) rethrow;
      }
    }
  }

  /// The page list of [chapter] and its first image.
  Future<Opened> _show(
    MangaKey key,
    String chapter,
    MangaSource? source,
  ) async {
    var standIn = false;
    final loaded = await _step(OpenStage.pages, key, chapter, () async {
      final got = await loadChapterPages(
        key: key,
        chapterUrl: chapter,
        downloads: downloads,
        source: source,
        standIns: standIns,
        onStandIn: () => standIn = true,
      );
      if (got.pages.isEmpty) {
        throw const ReaderLoadException('The chapter has no pages.');
      }
      return got;
    });
    final first = loaded.pages.first;
    try {
      await decode(await loadImage(first));
    } on Object catch (e) {
      throw _ImageFailure(
        first,
        e,
        chapterUrl: chapter,
        elsewhere: standIns?.whyNone(key),
      );
    }
    return (
      chapterUrl: chapter,
      pages: loaded.pages.length,
      standIn: standIn,
      offline: loaded.offline,
      host: Uri.tryParse(first.imageUrl)?.host ?? '',
      note: loaded.note,
    );
  }

  Future<T> _step<T>(
    OpenStage stage,
    MangaKey key,
    String? chapterUrl,
    Future<T> Function() body,
  ) async {
    try {
      return await body();
    } on Object catch (e) {
      throw OpenFailure(
        stage,
        e,
        chapterUrl: chapterUrl,
        elsewhere: stage == OpenStage.pages ? standIns?.whyNone(key) : null,
      );
    }
  }
}

/// Reads the size of the image in [bytes]; throws when they are none (a
/// protection page served as the image).
Future<void> decodeHeader(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    (await ui.ImageDescriptor.encoded(buffer)).dispose();
  } finally {
    buffer.dispose();
  }
}
