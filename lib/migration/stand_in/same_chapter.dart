import 'package:kartka/core/models/models.dart';

final _numberInUrl = RegExp(r'chapter-(\d+(?:\.\d+)?)');

/// The number of the chapter [url]: the one in [own] (its source's list),
/// else in [url] itself, else [number] (the reading position's).
double? chapterNumber(String url, List<ChapterInfo> own, double? number) =>
    own.where((c) => c.url == url).firstOrNull?.number ??
    double.tryParse(_numberInUrl.firstMatch(url)?.group(1) ?? '') ??
    (number == null ? null : cleanChapterNumber(number));

/// The urls in [list] (another source's) of the chapter [url] is in [own]:
/// the ones with its [chapterNumber], or the only chapter when both have one,
/// as a one-shot often has no number.
///
/// A one-shot is chapter 0 or 1 at one site and has no number at another
/// (MangaDex): it is the only one without a number there. A part of a chapter
/// may have another number elsewhere ([_samePart]).
List<String> sameChapter(
  String url,
  List<ChapterInfo> own,
  List<ChapterInfo> list, {
  double? number,
}) {
  if (own.length == 1 && own.first.url == url && list.length == 1) {
    return [list.first.url];
  }
  final wanted = chapterNumber(url, own, number);
  if (wanted == null) return const [];
  // [url] may be in a form the source no longer lists.
  if (own.length == 1 && list.length == 1 && wanted <= 1) {
    if ((list.first.number ?? 0) <= 1) return [list.first.url];
  }
  List<String> numbered(double? n) => [
    for (final c in list)
      if (n != null && c.number == n) c.url,
  ];
  final same = numbered(wanted);
  if (same.isNotEmpty) return same;
  if (wanted > 1) return numbered(_samePart(wanted, own, list));
  final blank = list.where((c) => c.number == null);
  return blank.length == 1 && (wanted == 0 || list.length == 1)
      ? [blank.first.url]
      : const [];
}

/// What [list] calls the part [wanted] of a chapter: 6.1 is 6.5 where both
/// sites have chapter 6 and one part more, and 47.2 is in 47 where one site
/// splits the chapter and the other does not. Null when unsure: a part the
/// other site lacks is never another chapter.
double? _samePart(
  double wanted,
  List<ChapterInfo> own,
  List<ChapterInfo> list,
) {
  final whole = wanted.floorToDouble();
  List<double> parts(List<ChapterInfo> of) => {
    for (final c in of)
      if (c.number case final n? when n.floorToDouble() == whole) n,
  }.toList()..sort();
  final mine = parts(own);
  final theirs = parts(list);
  final at = mine.indexOf(wanted);
  if (at < 0) return null;
  final split = !mine.contains(whole);
  if (theirs.length == 1 && theirs.first == whole && split) return whole;
  return mine.length == theirs.length && theirs.contains(whole) != split
      ? theirs[at]
      : null;
}

/// [n] as chapters are numbered: `47`, `47.2`.
String plainNumber(double n) => n == n.floorToDouble() ? '${n.toInt()}' : '$n';

/// The numbers of [list] next to [wanted], for the report of why a source
/// has nothing: `46 47.1 47.2`.
String numbersNear(double? wanted, List<ChapterInfo> list) {
  final all = {for (final c in list) ?c.number}.toList();
  if (all.isEmpty) return 'none';
  final to = wanted ?? 0;
  all.sort((a, b) => (a - to).abs().compareTo((b - to).abs()));
  return (all.take(5).toList()..sort()).map(plainNumber).join(' ');
}
