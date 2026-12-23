import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/reader/data/page_list_cache.dart';

/// Pages of one chapter and where they came from; [note] says so when they
/// are of another part than the one asked for ([StandInPages.pages]).
typedef ChapterPages = ({List<PageRef> pages, bool offline, String? note});

/// Why a chapter could not be opened.
class ReaderLoadException implements Exception {
  /// An error with a user-facing [message].
  const new(this.message);

  /// What went wrong, shown in the reader.
  final String message;

  @override
  String toString() => 'ReaderLoadException: $message';
}

/// The chapter is not downloaded and no source can fetch it (an
/// uninstalled plugin, or an unreachable Suwayomi server listing none, and
/// no other source has it): a
/// known state the reader shows, never a `reader.open` report (23686cca).
class ChapterUnavailable extends ReaderLoadException {
  /// The error, with its fixed message.
  const new()
    : super('This chapter is not downloaded and its source is not available.');
}

/// Loads the pages of [chapterUrl], downloaded copy first.
///
/// Offline pages are tried first so a downloaded chapter opens without
/// network; only when there are none is [source] asked, and waited for
/// (a source still being looked up), through [cache] when there is one
/// ([fresh]: Retry, which asks the source even if it is marked). When the
/// source blocks this device, lost the chapter or is not installed,
/// [standIns] brings the chapter from another one; [onStandIn] is called as
/// that search begins.
///
/// [onStep] is called after each major step finishes, for timing probes.
/// Steps: 'offline', 'source', 'pages'.
Future<ChapterPages> loadChapterPages({
  required MangaKey key,
  required String chapterUrl,
  required DownloadRepository? downloads,
  FutureOr<MangaSource?> source,
  PageListCache? cache,
  StandInPages? standIns,
  bool fresh = false,
  void Function(String step)? onStep,
  void Function()? onStandIn,
}) async {
  final offline = await downloads?.offlinePages(key, chapterUrl);
  onStep?.call('offline');
  if (offline != null && offline.isNotEmpty) {
    return (pages: _sorted(offline), offline: true, note: null);
  }
  final found = await source;
  onStep?.call('source');
  Future<List<PageRef>> fetch(MangaSource from, String url) =>
      cache?.pages(from, url, fresh: fresh) ?? from.pages(url);
  final List<PageRef> pages;
  String? note;
  if (standIns != null) {
    try {
      pages = await standIns.pages(
        key,
        found,
        chapterUrl,
        fetch,
        fresh: fresh,
        onStandIn: onStandIn,
        onNear: (n) => note = n,
      );
    } on Object catch (e) {
      if (e is UnknownSourceError) throw const ChapterUnavailable();
      rethrow;
    }
  } else if (found != null) {
    final (_, mangaUrl) = splitMangaKey(key);
    pages = await fetch(found, pageAddress(found, mangaUrl, chapterUrl));
  } else {
    throw const ChapterUnavailable();
  }
  onStep?.call('pages');
  return (pages: _sorted(pages), offline: false, note: note);
}

/// Loads the chapter the reader advances into, failing on [timeout] and on
/// a chapter with no pages (a blank screen would look like a hang).
Future<ChapterPages> loadNextChapterPages({
  required MangaKey key,
  required String chapterUrl,
  required DownloadRepository? downloads,
  required Duration timeout,
  MangaSource? source,
  PageListCache? cache,
  StandInPages? standIns,
}) async {
  final loaded = await loadChapterPages(
    key: key,
    chapterUrl: chapterUrl,
    downloads: downloads,
    source: source,
    cache: cache,
    standIns: standIns,
  ).timeout(timeout);
  if (loaded.pages.isEmpty) {
    throw const ReaderLoadException('The next chapter has no pages.');
  }
  return loaded;
}

/// What to show for a failed advance (still to be redacted).
String advanceFailureMessage(Object error) => switch (error) {
  ReaderLoadException(:final message) => message,
  TimeoutException(:final duration) =>
    'Timed out after ${duration?.inSeconds ?? '?'} s.',
  _ => '$error',
};

List<PageRef> _sorted(List<PageRef> pages) =>
    List.of(pages)..sort((a, b) => a.index.compareTo(b.index));
