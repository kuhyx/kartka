import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:kartka/app/shown_wait_watch.dart';
import 'package:kartka/browse/browse_scope.dart';
import 'package:kartka/browse/manga_detail_slot.dart';
import 'package:kartka/browse/state/chapter_order.dart';
import 'package:kartka/browse/state/manga_detail_controller.dart';
import 'package:kartka/browse/state/read_state.dart';
import 'package:kartka/browse/state/refresh_outcome.dart';
import 'package:kartka/browse/ui/chapter_tile.dart';
import 'package:kartka/browse/ui/continue_fab.dart';
import 'package:kartka/browse/ui/detail_header.dart';
import 'package:kartka/browse/ui/detail_menu.dart';
import 'package:kartka/browse/ui/detail_status.dart';
import 'package:kartka/browse/ui/refresh_mark.dart';
import 'package:kartka/browse/ui/rows_seen.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/ui/spoken_label.dart';
import 'package:material_ui/material_ui.dart';

/// `/manga/:sourceId/:mangaUrl`: a compact header, then the chapter list
/// (newest first, or unread first) right away; "Continue" floats, every
/// other action is in the app bar's overflow menu.
class MangaDetailScreen extends StatefulWidget {
  /// Creates the screen for the manga at [mangaUrl] in [sourceId].
  const new({required this.sourceId, required this.mangaUrl, super.key});

  /// Decoded source id.
  final String sourceId;

  /// Decoded manga url.
  final String mangaUrl;

  @override
  State<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends State<MangaDetailScreen> {
  MangaDetailController? _controller;
  late Stream<ReadMarks> _marks;

  /// The newest read marks [_marks] delivered (the slots' first unread).
  ReadMarks _lastMarks = ReadMarks.none;
  late Stream<ReadingProgress?> _progress;
  final GlobalKey _rows = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final deps = BrowseScope.of(context);
    final c = MangaDetailController(
      deps,
      sourceId: widget.sourceId,
      mangaUrl: widget.mangaUrl,
    );
    _controller = c;
    _marks = c.readMarks().map((m) => _lastMarks = m);
    _progress = c.progress();
    for (final slot in deps.detailSlots) {
      slot.opened(c.key);
    }
    unawaited(
      // Also when the screen was left meanwhile: the slots' work is
      // background work, not this screen's.
      c.load().then((_) {
        final read = readUrls(c.chapters, _lastMarks);
        final next = firstUnread(c.chapters, read)?.url;
        // The rows as the list shows them (newest first, unread on top
        // when that sort is on).
        final newestFirst = c.chapters.reversed.toList();
        final shown = deps.chapterSort.value
            ? unreadFirst(newestFirst, read)
            : newestFirst;
        final rows = [for (final ch in unreadOf(shown, read)) ch.url];
        for (final slot in deps.detailSlots) {
          slot.loaded(c.key, firstUnread: next, unreadRows: rows);
        }
      }),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// The list stopped with [unread] on screen: a slot can fetch them ahead.
  void _seen(MangaDetailController c, List<String> unread) {
    if (unread.isEmpty) return;
    final slots = BrowseScope.of(context).detailSlots;
    for (final slot in slots.whereType<RowsSeenSlot>()) {
      slot.rowsSeen(c.key, unread);
    }
  }

  /// Pull-to-refresh and the app-bar Refresh: re-fetch the chapter list,
  /// then say what changed.
  Future<void> _refresh() async {
    final outcome = await _controller!.refresh();
    if (!mounted) return;
    // A site that refuses the app is a state (the banner says it), no error.
    final failed =
        outcome is RefreshFailed && refusingSite(outcome.error) == null;
    showMark(context, RefreshMark(outcome), error: failed);
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller!;
    final sort = BrowseScope.of(context).chapterSort;
    return ListenableBuilder(
      listenable: Listenable.merge([c, sort]),
      builder: (context, _) => StreamBuilder<ReadMarks>(
        stream: _marks,
        initialData: ReadMarks.none,
        builder: (context, snap) {
          final read = readUrls(c.chapters, snap.data!);
          final details = c.details;
          return Scaffold(
            appBar: AppBar(
              actions: [
                IconButton(
                  icon: const Icon(Icons.refresh, semanticLabel: 'Refresh'),
                  tooltip: 'Refresh',
                  onPressed: () => unawaited(_refresh()),
                ),
                if (details != null)
                  DetailMenu(controller: c, details: details, read: read),
              ],
            ),
            floatingActionButton: details == null
                ? null
                : ContinueFab(controller: c, progress: _progress, read: read),
            body: details == null
                ? DetailStatus(c)
                : _list(
                    context,
                    c,
                    details,
                    snap.data!,
                    read,
                    unread: sort.value,
                  ),
          );
        },
      ),
    );
  }

  Widget _list(
    BuildContext context,
    MangaDetailController c,
    MangaDetails details,
    ReadMarks marks,
    Set<String> read, {
    required bool unread,
  }) {
    final banner = staleBanner(c);
    final canDownload = BrowseScope.of(context).downloads != null;
    final newestFirst = c.chapters.reversed.toList();
    final shown = unread ? unreadFirst(newestFirst, read) : newestFirst;
    final list = RefreshIndicator(
      onRefresh: _refresh,
      child: RowsSeen(
        list: _rows,
        onSeen: (seen) => _seen(c, [
          for (final i in seen)
            if (i < shown.length && !read.contains(shown[i].url)) shown[i].url,
        ]),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (banner != null) SliverToBoxAdapter(child: banner),
            SliverToBoxAdapter(child: DetailHeader(details: details)),
            // No count over a list still loading: 0 would read as empty.
            if (!c.listPending || c.chapters.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  child: SpokenLabel(
                    semanticLabel: '${c.chapters.length} chapters',
                    child: ExcludeSemantics(
                      child: Row(
                        children: [
                          const Icon(Icons.format_list_numbered),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            '${c.chapters.length}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            SliverList.builder(
              key: _rows,
              itemCount: shown.length,
              itemBuilder: (_, i) => ChapterTile(
                controller: c,
                chapter: shown[i],
                read: read.contains(shown[i].url),
                pages: pagesRead(shown[i], marks),
                canDownload: canDownload,
              ),
            ),
            // Room under the last row, so the FAB never covers its buttons.
            const SliverToBoxAdapter(
              child: SizedBox(height: AppSpacing.xxl * 2),
            ),
          ],
        ),
      ),
    );
    // Stale content is on screen while the network refreshes it.
    if (!c.loading) return list;
    const bar = LinearProgressIndicator();
    return Stack(
      children: [
        list,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // With stored chapters to read and tap, the refresh is background
          // work, not a wait (2d26b6d5); with none, the reader waits on it:
          // on fresh details, for the source's chapter list (9f7cad2f).
          child: c.chapters.isNotEmpty
              ? bar
              : ShownWaitWatch(
                  operation: c.listPending
                      ? 'details.chapters'
                      : 'details.refresh',
                  child: bar,
                ),
        ),
      ],
    );
  }
}
