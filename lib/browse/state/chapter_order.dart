import 'package:kartka/core/models/models.dart';

/// [chapters] oldest-first. When every chapter has a number they are sorted
/// by it (stable, so same-number releases keep source order); otherwise the
/// source order is trusted and reversed, since sources list newest-first.
List<ChapterInfo> readingOrder(List<ChapterInfo> chapters) {
  if (chapters.every((c) => c.number != null)) {
    final indexed = chapters.indexed.toList()
      ..sort((a, b) {
        final byNumber = a.$2.number!.compareTo(b.$2.number!);
        return byNumber != 0 ? byNumber : a.$1.compareTo(b.$1);
      });
    return [for (final (_, c) in indexed) c];
  }
  return chapters.reversed.toList();
}

/// The chapter "Read" opens: the first unread one in [order], or the first
/// chapter when everything is read; null when there are no chapters.
ChapterInfo? firstUnread(List<ChapterInfo> order, Set<String> read) {
  for (final c in order) {
    if (!read.contains(c.url)) return c;
  }
  return order.isEmpty ? null : order.first;
}

/// The chapter Continue opens: the one at the reading [position], else the
/// first unread one of [order]. A position on a Flash animation
/// ([isFlashChapter]) goes on with the chapter after it, or the last one.
String? continueUrl(
  ReadingProgress? position,
  List<ChapterInfo> order,
  Set<String> read,
) {
  if (position != null && !isFlashChapter(position.chapterUrl)) {
    return position.chapterUrl;
  }
  final shown = [
    for (final c in order)
      if (!isFlashChapter(c.url)) c,
  ];
  if (position == null) return firstUnread(shown, read)?.url;
  for (final c in shown) {
    if ((c.number ?? -1) > position.chapterNumber) return c.url;
  }
  return shown.lastOrNull?.url;
}

/// Chapters of [order] whose url is not in [read], order kept.
List<ChapterInfo> unreadOf(List<ChapterInfo> order, Set<String> read) => [
  for (final c in order)
    if (!read.contains(c.url)) c,
];

/// [shown] with its unread chapters moved to the top ("Unread first"): a
/// stable partition, so both halves keep the order they were shown in.
List<ChapterInfo> unreadFirst(List<ChapterInfo> shown, Set<String> read) => [
  ...shown.where((c) => !read.contains(c.url)),
  ...shown.where((c) => read.contains(c.url)),
];
