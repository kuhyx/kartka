import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/migration/auto/auto_lookup.dart' show lookupTitleScore;
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/candidates/candidate_finder.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/platform/extension_runtime.dart';

/// A manga on another source, with its chapter list there.
typedef StandIn = ({
  MangaSource source,
  String mangaUrl,
  List<ChapterInfo> chapters,
});

final _numberInUrl = RegExp(r'chapter-(\d+(?:\.\d+)?)');

/// The urls in [list] (another source's) of the chapter [url] is in [own]:
/// the ones with its number, or the only chapter when both have one, as a
/// one-shot often has no number. The number is the one in [own], else in
/// [url] itself, else [number] (the reading position's).
///
/// A one-shot is chapter 0 or 1 at one site and has no number at another
/// (MangaDex): it is the only one without a number there.
List<String> sameChapter(
  String url,
  List<ChapterInfo> own,
  List<ChapterInfo> list, {
  double? number,
}) {
  if (own.length == 1 && own.first.url == url && list.length == 1) {
    return [list.first.url];
  }
  final wanted =
      own.where((c) => c.url == url).firstOrNull?.number ??
      double.tryParse(_numberInUrl.firstMatch(url)?.group(1) ?? '') ??
      number;
  if (wanted == null) return const [];
  // [url] may be in a form the source no longer lists.
  if (own.length == 1 && list.length == 1 && wanted <= 1) {
    if ((list.first.number ?? 0) <= 1) return [list.first.url];
  }
  final same = [
    for (final c in list)
      if (c.number == wanted) c.url,
  ];
  if (same.isNotEmpty || wanted > 1) return same;
  final blank = list.where((c) => c.number == null);
  return blank.length == 1 && (wanted == 0 || list.length == 1)
      ? [blank.first.url]
      : const [];
}

/// A manga read outside the library as the entry to search for; null when
/// this device stored no [details] of it.
LibraryEntry? entryOfDetails(MangaKey key, MangaDetails? details) {
  if (details == null) return null;
  final (sourceId, mangaUrl) = splitMangaKey(key);
  final never = DateTime.utc(1970);
  return LibraryEntry(
    key: key,
    sourceId: sourceId,
    mangaUrl: mangaUrl,
    title: details.title,
    addedAt: never,
    updatedAt: never,
  );
}

/// Finds a manga's stand-in among other sources: only a match as sure as the
/// automatic migration's ([sureTargets]), since a weak one would show pages
/// of another manga.
class StandInFinder {
  /// Asks the next target [hedge] after the one before it, if that one is
  /// still busy.
  new({
    this.hedge = const Duration(seconds: 2),
    this.timeout = const Duration(seconds: 15),
  });

  /// The head start of each target over the next.
  final Duration hedge;

  /// Longest wait for one request.
  final Duration timeout;

  /// The first of [targets] (best first) that has [entry]'s chapter at
  /// [chapterUrl]; null when none does. A target is asked when the one
  /// before it had nothing, or is still busy after [hedge]. [stored] is what
  /// this device stored of the entry, [known] what a metadata service knows,
  /// [number] the chapter's number when neither has it ([sameChapter]).
  /// [onError] hears every failed request to a target, [onMiss] why one of
  /// them has nothing.
  Future<StandIn?> find(
    LibraryEntry entry,
    String chapterUrl,
    List<MangaSource> targets, {
    DupeFacts? stored,
    MangaFacts? known,
    double? number,
    void Function(MangaSource source, Object error)? onError,
    void Function(String why)? onMiss,
  }) async {
    final result = Completer<StandIn?>();
    final asking = <Future<void>>[];
    for (final target in targets) {
      if (result.isCompleted) break;
      final asked =
          _on(
            target,
            entry,
            (list) => sameChapter(
              chapterUrl,
              stored?.chapters ?? const [],
              list,
              number: number,
            ).isNotEmpty,
            stored,
            known,
            onError,
            onMiss,
          ).then(
            (found) {
              if (found != null && !result.isCompleted) result.complete(found);
            },
            onError: (Object e, StackTrace s) {
              // A download's call, cancelled for the page on screen: it goes
              // again later, so this is no answer.
              if (e is ExtensionCallCancelled && !result.isCompleted) {
                result.completeError(e, s);
              }
              onMiss?.call('${target.ref.name}: $e');
            },
          );
      asking.add(asked);
      await Future.any([
        asked,
        result.future.then<void>((_) {}, onError: (Object _) {}),
        Future<void>.delayed(hedge),
      ]);
    }
    unawaited(
      asking.wait.then((_) {
        if (!result.isCompleted) result.complete(null);
      }),
    );
    return await result.future;
  }

  Future<StandIn?> _on(
    MangaSource target,
    LibraryEntry entry,
    bool Function(List<ChapterInfo> list) hasChapter,
    DupeFacts? stored,
    MangaFacts? known,
    void Function(MangaSource source, Object error)? onError,
    void Function(String why)? onMiss,
  ) async {
    // The finder scores around a request that failed: a cancelled one has to
    // go again, not count as "nothing there".
    ExtensionCallCancelled? cancelled;
    final found =
        await CandidateFinder(
          [target],
          timeout: timeout,
          enough: lookupTitleScore,
          onError: (e) {
            if (e is ExtensionCallCancelled) cancelled = e;
            onError?.call(target, e);
          },
        ).find(
          entry,
          storedDetails: stored?.details,
          storedChapters: stored?.chapters,
          known: known,
        );
    if (cancelled case final e?) throw e;
    final sure = sureTargets(found);
    // The serialized series and its `(Pre-Serialization)` one are both sure
    // matches, and only one of them has the chapter.
    for (final to in sure) {
      final list = await target.chapters(to.manga.url).timeout(timeout);
      if (hasChapter(list)) {
        return (source: target, mangaUrl: to.manga.url, chapters: list);
      }
    }
    onMiss?.call(
      sure.isEmpty
          ? describe(found)
          : '${target.ref.name}: not the chapter, in '
                '${[for (final c in sure) '"${c.manga.title}" ${c.chapters}'].join(', ')}',
    );
    return null;
  }
}
