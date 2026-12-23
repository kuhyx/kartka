import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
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
/// the ones with its number (else the number in [url] itself), or the only
/// chapter when both have one, as a one-shot often has no number.
List<String> sameChapter(
  String url,
  List<ChapterInfo> own,
  List<ChapterInfo> list,
) {
  if (own.length == 1 && own.first.url == url && list.length == 1) {
    return [list.first.url];
  }
  final number =
      own.where((c) => c.url == url).firstOrNull?.number ??
      double.tryParse(_numberInUrl.firstMatch(url)?.group(1) ?? '');
  if (number == null) return const [];
  return [
    for (final c in list)
      if (c.number == number) c.url,
  ];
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
/// automatic migration's ([pickTarget]), since a weak one would show pages
/// of another manga.
class StandInFinder {
  /// Asks the next target [hedge] after the one before it, if that one is
  /// still busy.
  new({
    this.hedge = const Duration(seconds: 3),
    this.timeout = const Duration(seconds: 15),
  });

  /// The head start of each target over the next.
  final Duration hedge;

  /// Longest wait for one request.
  final Duration timeout;

  /// The first of [targets] (best first) that has [entry]'s chapter at
  /// [chapterUrl]; null when none does. A target is asked when the one
  /// before it had nothing, or is still busy after [hedge]. [stored] is what
  /// this device stored of the entry, [known] what a metadata service knows.
  /// [onError] hears every failed request to a target.
  Future<StandIn?> find(
    LibraryEntry entry,
    String chapterUrl,
    List<MangaSource> targets, {
    DupeFacts? stored,
    MangaFacts? known,
    void Function(MangaSource source, Object error)? onError,
  }) async {
    final result = Completer<StandIn?>();
    final asking = <Future<void>>[];
    for (final target in targets) {
      if (result.isCompleted) break;
      final asked = _on(target, entry, chapterUrl, stored, known, onError).then(
        (found) {
          if (found != null && !result.isCompleted) result.complete(found);
        },
        onError: (Object e, StackTrace s) {
          // A download's call, cancelled for the page on screen: it goes
          // again later, so this is no answer.
          if (e is ExtensionCallCancelled && !result.isCompleted) {
            result.completeError(e, s);
          }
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
    DupeFacts? stored,
    MangaFacts? known,
    void Function(MangaSource source, Object error)? onError,
  ) async {
    // The finder scores around a request that failed: a cancelled one has to
    // go again, not count as "nothing there".
    ExtensionCallCancelled? cancelled;
    final found =
        await CandidateFinder(
          [target],
          timeout: timeout,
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
    if (pickTarget(found) case AutoMove(:final to)) {
      final list = await target.chapters(to.manga.url).timeout(timeout);
      if (sameChapter(chapterUrl, stored?.chapters ?? const [], list).isEmpty) {
        return null;
      }
      return (source: target, mangaUrl: to.manga.url, chapters: list);
    }
    return null;
  }
}
