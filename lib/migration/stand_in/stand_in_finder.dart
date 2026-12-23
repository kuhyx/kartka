import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/migration/auto/auto_lookup.dart' show lookupTitleScore;
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/candidates/candidate_finder.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/migration/stand_in/same_chapter.dart';
import 'package:kartka/platform/extension_runtime.dart';

export 'package:kartka/migration/stand_in/same_chapter.dart';

/// A manga on another source, with its chapter list there.
typedef StandIn = ({
  MangaSource source,
  String mangaUrl,
  List<ChapterInfo> chapters,
});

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
  /// them has nothing, [onSure] each sure match that lacks the chapter.
  Future<StandIn?> find(
    LibraryEntry entry,
    String chapterUrl,
    List<MangaSource> targets, {
    DupeFacts? stored,
    MangaFacts? known,
    double? number,
    void Function(MangaSource source, Object error)? onError,
    void Function(String why)? onMiss,
    void Function(StandIn found)? onSure,
  }) async {
    final result = Completer<StandIn?>();
    final asking = <Future<void>>[];
    for (final target in targets) {
      if (result.isCompleted) break;
      final asked =
          _on(
            target,
            entry,
            chapterUrl,
            number,
            stored,
            known,
            onError,
            onMiss,
            onSure,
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
    String chapterUrl,
    double? number,
    DupeFacts? stored,
    MangaFacts? known,
    void Function(MangaSource source, Object error)? onError,
    void Function(String why)? onMiss,
    void Function(StandIn found)? onSure,
  ) async {
    // The finder scores around a request that failed: a cancelled one has to
    // go again, not count as "nothing there".
    ExtensionCallCancelled? cancelled;
    final own = stored?.chapters ?? const <ChapterInfo>[];
    final wanted = chapterNumber(chapterUrl, own, number);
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
          readChapter: wanted,
          storedDetails: stored?.details,
          storedChapters: stored?.chapters,
          known: known,
        );
    if (cancelled case final e?) throw e;
    final sure = sureTargets(found);
    // The serialized series and its `(Pre-Serialization)` one are both sure
    // matches, and only one of them has the chapter.
    final near = <String>[];
    for (final to in sure) {
      final list = await target.chapters(to.manga.url).timeout(timeout);
      final here = (source: target, mangaUrl: to.manga.url, chapters: list);
      if (sameChapter(chapterUrl, own, list, number: number).isNotEmpty) {
        return here;
      }
      onSure?.call(here);
      near.add('"${to.manga.title}" ${numbersNear(wanted, list)}');
    }
    onMiss?.call(
      sure.isEmpty
          ? describe(found)
          : '${target.ref.name}: not the chapter '
                '${numbersNear(wanted, own)} -> $wanted, in ${near.join(', ')}',
    );
    return null;
  }
}
