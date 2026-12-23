import 'dart:typed_data';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/page_address.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/downloads/engine/host_limiter.dart';
import 'package:kartka/downloads/engine/retry.dart';
import 'package:kartka/downloads/keys.dart';
import 'package:kartka/downloads/queue/download_index.dart';
import 'package:kartka/downloads/queue/download_task.dart';
import 'package:kartka/platform/platform.dart';

/// Fetches the bytes of one page (normally `PageImageLoader.load`).
typedef PageLoader = Future<Uint8List> Function(PageRef page);

/// Finds the source serving `sourceId`, or `null` when none is installed.
typedef SourceLookup = Future<MangaSource?> Function(String sourceId);

/// Thrown inside a download when it was paused or cancelled.
class DownloadStopped implements Exception {
  /// Creates the signal.
  const new();
}

/// Whether a failed page is worth another attempt: network errors, 408,
/// 429 and 5xx are; other 4xx, a site blocking this device and a stop
/// request are not.
bool isRetryable(Object error) {
  if (error is DownloadStopped || isBlockedError(error)) return false;
  if (error is KartkaHttpException) {
    final s = error.statusCode;
    return s == 408 || s == 429 || s >= 500;
  }
  return true;
}

/// Downloads one chapter into [BlobStore], page by page.
///
/// Requests are capped per host by [limiter] (the page-list call counts
/// against `source:<id>`), and each one is retried per [policy].
class DownloadEngine {
  /// Creates an engine.
  new({
    required this.blobs,
    required this.loadPage,
    required this.sourceFor,
    HostLimiter? limiter,
    this.policy = const RetryPolicy(),
    this.sleep = realSleep,
    this.shownPageIdle = _nothing,
    this.standIns = _noStandIns,
    DateTime Function()? now,
  }) : limiter = limiter ?? HostLimiter(),
       _now = now ?? DateTime.now;

  /// Where pages go.
  final BlobStore blobs;

  /// How page bytes are fetched.
  final PageLoader loadPage;

  /// Resolves a task's source.
  final SourceLookup sourceFor;

  /// Per-host concurrency cap shared by every running chapter.
  final HostLimiter limiter;

  /// Retry policy for the page list and each page.
  final RetryPolicy policy;

  /// Backoff sleep (injectable for tests).
  final Sleep sleep;

  /// Completes once the reader's shown page is in (`ShownPageGate.idle`):
  /// each page waits for it, once it has its slot on the host, so a
  /// download never puts the page on screen behind its own (28fffd0a).
  final Future<void> Function() shownPageIdle;

  /// Brings the chapter from another source when its own blocks this device.
  final StandInPages? Function() standIns;

  final DateTime Function() _now;

  /// Downloads [task]'s chapter. Pages already in [blobs] (an interrupted
  /// earlier run) are kept. Throws [DownloadStopped] when [shouldStop]
  /// turns true before a page starts, or the last error of a page.
  Future<OfflineChapter> download(
    DownloadTask task, {
    required void Function(DownloadState state) onProgress,
    bool Function() shouldStop = _never,
  }) async {
    final source = await sourceFor(task.sourceId);
    // Nothing lists it: an uninstalled plugin, or (often) a Suwayomi
    // server that could not be reached, whose provider lists no sources.
    if (source == null) throw UnknownSourceError(task.sourceId);
    final url = task.chapter.url;
    var standIn = false;
    final pages = await _guarded(
      'source:${task.sourceId}',
      shouldStop,
      // The page list too: on a device extension it is a call to the same
      // site, and a reader opening beside it waits for both (28fffd0a).
      () async {
        await shownPageIdle();
        Future<List<PageRef>> fetch(MangaSource from, String url) =>
            from.pages(url);
        return await (standIns()?.pages(
              task.mangaKey,
              source,
              url,
              fetch,
              onStandIn: () => standIn = true,
            ) ??
            fetch(
              source,
              pageAddress(source, splitMangaKey(task.mangaKey).$2, url),
            ));
      },
    );
    if (pages.isEmpty) throw StateError('chapter $url has no pages');
    final stored = await _stored(task, standIn: standIn);
    var done = 0;
    var bytes = 0;
    void report() => onProgress(
      DownloadState(
        status: DownloadStatus.downloading,
        pagesDone: done,
        pagesTotal: pages.length,
      ),
    );
    report();
    await Future.wait([
      for (final page in pages)
        _page(task, page, stored, shouldStop).then((size) {
          bytes += size;
          done++;
          report();
        }),
    ]);
    return OfflineChapter(
      chapter: task.chapter,
      pageCount: pages.length,
      bytes: bytes,
      downloadedAt: _now(),
    );
  }

  /// The page blobs an earlier run left for [task]. Pages of a stand-in and
  /// of the own source may be cut and numbered differently, so they never
  /// mix: a stand-in's run drops what is there and leaves a mark, and the
  /// next run drops what is under the mark.
  Future<Set<String>> _stored(
    DownloadTask task, {
    required bool standIn,
  }) async {
    final prefix = chapterBlobPrefix(task.mangaKey, task.chapter.url);
    final mark = '${prefix}stand-in';
    final stored = {...await blobs.list(prefix)};
    if (!standIn && !stored.contains(mark)) return stored;
    // The mark goes last: a kill before that finds it again.
    for (final key in stored.difference({mark})) {
      await blobs.delete(key);
    }
    if (standIn) {
      await blobs.put(mark, Uint8List(1));
    } else {
      await blobs.delete(mark);
    }
    return {};
  }

  /// Stores one page unless already stored; returns its size in bytes.
  Future<int> _page(
    DownloadTask task,
    PageRef page,
    Set<String> stored,
    bool Function() shouldStop,
  ) async {
    final key = pageBlobKey(task.mangaKey, task.chapter.url, page.index);
    final existing = stored.contains(key) ? await blobs.get(key) : null;
    if (existing != null) return existing.length;
    final Uint8List data;
    try {
      data = await _guarded(hostOf(page.imageUrl), shouldStop, () async {
        // In the host's slot, so a shown page that starts mid-chapter holds
        // back every page after it, not only the ones not yet queued.
        await shownPageIdle();
        return await loadPage(page);
      });
    } on Object catch (e) {
      // Images a site refuses: the next run reads another source.
      standIns()?.imageFailed(task.mangaKey, page, e);
      rethrow;
    }
    await blobs.put(key, data);
    return data.length;
  }

  Future<T> _guarded<T>(
    String host,
    bool Function() shouldStop,
    Future<T> Function() job,
  ) {
    Future<T> attempt() => limiter.run(host, () async {
      while (true) {
        if (shouldStop()) throw const DownloadStopped();
        try {
          return await runAsBackground(job);
        } on ExtensionCallCancelled {
          // Cancelled for a shown page (64f0bd6f): not a failure. The job
          // waits for the shown page again before its next call.
        }
      }
    });
    return retry(
      attempt,
      policy: policy,
      shouldRetry: isRetryable,
      sleep: sleep,
    );
  }
}

bool _never() => false;

Future<void> _nothing() async {}

StandInPages? _noStandIns() => null;
