import 'dart:typed_data';

import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/reader/data/page_image_warmer.dart';
import 'package:kartka/reader/data/page_list_cache.dart';
import 'package:kartka/reader/data/reader_prefs.dart';
import 'package:kartka/reader/logic/shown_page_wait.dart';
import 'package:kartka/reader/ui/page_precache.dart';

/// Everything the reader talks to, injected so tests use fakes.
class ReaderDeps {
  /// Bundles the reader's collaborators.
  const new({
    required this.findSource,
    required this.prefs,
    required this.loadImage,
    this.progress,
    this.downloads,
    this.now = DateTime.now,
    this.diagnostics,
    this.advanceTimeout = const Duration(seconds: 30),
    this.precache = precacheQuietly,
    this.pageLists,
    this.standIns,
    this.storedChapters,
    this.imageStarted,
    this.shownPages,
  });

  /// The source with this id, or null when it is not installed.
  final Future<MangaSource?> Function(String sourceId) findSource;

  /// Where reading progress and read marks go; null when the library part
  /// is not installed, in which case the reader still reads.
  final ProgressRepository? progress;

  /// Downloaded chapters, when the downloads part is installed.
  final DownloadRepository? downloads;

  /// Reader preferences.
  final ReaderPrefs prefs;

  /// Loads one page image (foundation's `PageImageLoader.load`).
  final Future<Uint8List> Function(PageRef page) loadImage;

  /// Clock for progress timestamps.
  final DateTime Function() now;

  /// Where failures to advance to the next chapter are logged.
  final DiagnosticsLog? diagnostics;

  /// How long the next chapter's page list may take before it counts as
  /// failed.
  final Duration advanceTimeout;

  /// Decodes the pages around the current one before they are swiped in.
  final PagePrecache precache;

  /// Page lists fetched ahead and sources marked as needing a WebView;
  /// one per app run, so it outlives a reader route.
  final PageListCache? pageLists;

  /// Brings a chapter from another source when its own blocks this device
  /// (the migration part's). Null: the block fails the open.
  final StandInPages? standIns;

  /// The chapter list this device stored for a manga (browse's
  /// [StoredChapterLists]); it names the next chapter before the source's
  /// list arrives. Null when browse is not installed.
  final StoredChapterLists? storedChapters;

  /// When [loadImage]'s fetch of a page started, if it joined one already
  /// running (`PageImageWarmer.started`); null: it starts at the call.
  final PageStart? Function(PageRef page)? imageStarted;

  /// The gate the shown page holds while it loads, so background work on
  /// sources waits for it (28fffd0a). Null: nothing waits.
  final ShownPageWait? shownPages;
}
