import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/stand_in/stand_in_finder.dart';

/// A manga elsewhere without the wanted chapter: the [urls] of the nearest
/// part it has, [gap] away, and the [note] the reader shows with it.
typedef NearChapter = ({
  StandIn found,
  List<String> urls,
  double gap,
  String note,
});

/// The number in [list] nearest to the chapter [wanted] it lacks: a part of
/// the same whole chapter, or the first chapter for one before it (0, where
/// this site counts from 1). Null when there is none: another whole chapter
/// is no answer.
double? nearNumber(double wanted, List<ChapterInfo> list) {
  final all = {for (final c in list) ?c.number}.toList()..sort();
  final parts = all.where((n) => n.floor() == wanted.floor()).toList()
    ..sort((a, b) => (a - wanted).abs().compareTo((b - wanted).abs()));
  if (parts.isNotEmpty) return parts.first;
  return wanted < 1 && all.isNotEmpty && all.first < 2 ? all.first : null;
}

/// What a search met that has the manga but not the chapter: the last
/// resort when no source has it (Girls' Last Tour 47.2 is in no list but its
/// own, which is blocked, bcf6a474).
class NearChapters {
  final _met = <String, NearChapter>{};

  /// Keeps [found] if it has a part near the chapter [wanted].
  void add(StandIn found, double? wanted) {
    if (wanted == null) return;
    final near = nearNumber(wanted, found.chapters);
    if (near == null) return;
    final name = found.source.ref.name;
    _met['${found.source.ref.id} ${found.mangaUrl}'] = (
      found: found,
      urls: [
        for (final c in found.chapters)
          if (c.number == near) c.url,
      ],
      gap: (near - wanted).abs(),
      note:
          'No site this device reaches has chapter ${plainNumber(wanted)}. '
          'This is chapter ${plainNumber(near)} from $name.',
    );
  }

  /// The nearest ones, at most [count].
  List<NearChapter> best(int count) =>
      (_met.values.toList()..sort((a, b) => a.gap.compareTo(b.gap)))
          .take(count)
          .toList();
}
