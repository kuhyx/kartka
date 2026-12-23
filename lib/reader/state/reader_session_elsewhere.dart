part of 'reader_session.dart';

/// Leaving a source whose images are refused.
extension _Elsewhere on ReaderSession {
  /// The shown page [ref] failed with [e]. When its site refuses this device
  /// the images, though its page lists come (MangaDot's, bcf6a474), the
  /// chapter is read from another source, as after a refused page list. With
  /// none, the page keeps its error. Once for each chapter and source.
  Future<void> _readElsewhere(PageRef ref, Object e) async {
    final standIns = deps.standIns;
    if (standIns == null || _disposed || phase != ReaderPhase.ready) return;
    if (!identical(pages.elementAtOrNull(page), ref)) return;
    final refusing = standIns.imageFailed(key, ref, e);
    final at = segment;
    final url = segments[at].url;
    if (refusing == null || !_refused.add((url, refusing))) return;
    // The search is a known wait, as [_searchStandIn]'s.
    _standIn = slowSource = true;
    phase = ReaderPhase.loading;
    notifyListeners();
    ChapterPages? found;
    try {
      found = await runAsShown(
        () => loadChapterPages(
          key: key,
          chapterUrl: url,
          downloads: deps.downloads,
          source: _source,
          cache: deps.pageLists,
          standIns: standIns,
        ),
      );
    } on Object {
      // The page's own error says it.
    }
    if (_disposed) return;
    if (found != null && found.pages.isNotEmpty) _putPages(at, url, found);
    phase = ReaderPhase.ready;
    _prefetch();
    _maybeLoadNext();
    notifyListeners();
  }

  /// Puts [found] in the place of the chapter at [at]. The chapters loaded
  /// after it go: they are of the source just left.
  void _putPages(int at, String url, ChapterPages found) {
    for (final s in segments.sublist(at)) {
      s.recorder.dispose();
    }
    segments.removeRange(at, segments.length);
    _flat = _flat.sublist(0, segments.isEmpty ? 0 : strip.pageCount);
    _cache?.dropFrom(_flat.length);
    final last = found.pages.length - 1;
    if (page > last) page = last;
    // The other source may cut the chapter shorter: its last page, reached
    // that way, is not read.
    _add(url, found, landing: page == last && last > 0 ? page : null);
  }
}
