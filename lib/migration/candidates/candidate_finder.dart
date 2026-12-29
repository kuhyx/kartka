import 'dart:async';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/migration/address_name.dart';
import 'package:kartka/migration/candidates/migration_candidate.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/source_health/install/keep_plan.dart';

export 'package:kartka/migration/candidates/migration_candidate.dart';

/// Target sources searched per entry unless said otherwise
/// ([CandidateFinder.maxSources]).
const int maxTargets = 5;

/// Alternatives kept per entry.
const int maxCandidates = 5;

/// Hits per entry whose details (authors, description) are fetched.
const int defaultDetailedHits = 3;

/// Alt titles searched per source when the title finds nothing good.
const int maxAltQueries = 3;

/// Lowest title score of a hit worth keeping.
const double minTitleScore = 0.5;

/// [keep] (installed keep sources, best rank first) with [atsumaru] put
/// among the first [maxTargets] when installed and not already listed.
List<MangaSource> migrationTargets(
  List<MangaSource> keep, {
  required MangaSource? atsumaru,
}) {
  final out = [...keep];
  if (atsumaru != null && !out.any((s) => s.ref.id == atsumaru.ref.id)) {
    out.insert(out.length < maxTargets ? out.length : maxTargets - 1, atsumaru);
  }
  return out;
}

class _Hit {
  new(this.source, this.rank, this.manga, this.title, this.order);

  final MangaSource source;
  final int rank;
  final MangaSummary manga;
  final double title;
  final int order;
}

/// Finds the alternatives of library entries on [targets] (best first).
/// One finder is one session: searches, details and chapter lists are
/// cached per source and query (or url), failures included, and a source
/// that blocks this network is asked nothing more: a run sent MangaFire
/// about a search a second while it refused every one (bcf6a474).
class CandidateFinder {
  /// Creates the finder; [timeout] bounds each request and the best
  /// [detailedHits] hits of an entry get their details fetched.
  new(
    this.targets, {
    this.timeout = const Duration(seconds: 15),
    this.detailedHits = defaultDetailedHits,
    this.enough = closeTitleScore,
    this.maxSources = maxTargets,
    this.onError,
    this.quiet,
    this.ownTurn,
  });

  /// Target sources, best first ([migrationTargets]).
  final List<MangaSource> targets;

  /// Longest wait for one search, details or chapter list.
  final Duration timeout;

  /// Holds each request back while the user taps around, outside [timeout]
  /// (null: a screen waits for the result).
  final UserQuiet? quiet;

  /// Waits for a turn on the entry's own source, by id; its details and
  /// chapter list then go as look-ahead. The user reads there: sent as
  /// shown calls, they (a list of 495 chapters is three requests) held both
  /// of the requests a second MangaFire serves when a chapter was tapped
  /// (d4a6f1c5, 971debc8). Null: they go at once, as shown.
  final Future<void> Function(String sourceId)? ownTurn;

  bool _stopped = false;

  /// Sends no further request: the screen that waited was left.
  void stop() => _stopped = true;

  /// Hits per entry whose details are fetched (a hit without them cannot
  /// reach [strongMatch] once the entry's own are known).
  final int detailedHits;

  /// The title score of a hit that ends the search on its source; under it
  /// the other names are searched too.
  final double enough;

  /// Sources searched per entry at most (its own excluded).
  final int maxSources;

  /// Hears every failed request, also those a score is made without.
  final void Function(Object error)? onError;

  /// Sources searched at once.
  static const concurrency = 2;

  final _searches = <String, Future<List<MangaSummary>>>{};
  final _details = <String, Future<MangaDetails?>>{};
  final _chapters = <String, Future<List<ChapterInfo>?>>{};
  final _blocked = <String, Object>{};

  /// The alternatives of [entry], whose own source is [own] (null when not
  /// installed) and whose progress is at [readChapter]. A [query] (manual
  /// search) replaces the title and alt titles as the only search, and
  /// searches [own] too (after the targets): a series can be re-listed on
  /// the same site under a new address. The entry itself is never a hit.
  /// [onUpdate] hears a partial result each time a source's search ends
  /// (title-only scores, no chapter counts yet), before the final one.
  /// [storedDetails] and [storedChapters] (what this device stored of the
  /// entry) stand in for what the own source does not answer. [known] is
  /// what a metadata service knows of it (other names, authors).
  Future<EntryCandidates> find(
    LibraryEntry entry, {
    MangaSource? own,
    double? readChapter,
    String? query,
    void Function(EntryCandidates partial)? onUpdate,
    MangaDetails? storedDetails,
    List<ChapterInfo>? storedChapters,
    MangaFacts? known,
  }) async {
    // In the background: the own source is often the slow or broken one,
    // and only alt-title searches and the final scores need it.
    final ownFacts =
        (own == null
                ? Future<(MangaDetails?, List<ChapterInfo>?)>.syncValue((
                    null,
                    null,
                  ))
                : (
                    _detailsOf(own, entry.mangaUrl, own: true),
                    _chaptersOf(own, entry.mangaUrl, own: true),
                  ).wait)
            .then(
              ((MangaDetails?, List<ChapterInfo>?) r) =>
                  (r.$1 ?? storedDetails, r.$2 ?? storedChapters),
            );
    var wanted = MangaFacts(
      title: entry.title,
      altTitles: addressNames(entry.mangaUrl).take(1).toList(),
      readChapter: readChapter,
    );
    if (known != null) wanted = wanted.withKnown(known);
    if (query != null) wanted = wanted.withName(query);
    var match = SameManga(wanted);
    final picked = [
      ...targets.where((s) => s.ref.id != entry.sourceId).take(maxSources),
      if (query != null && own != null) own,
    ];
    final states = List.filled(picked.length, LaneState.searching);
    final hits = <_Hit>[];
    Object? searchError;
    List<Lane> lanes() => [
      for (var i = 0; i < picked.length; i++)
        (source: picked[i], state: states[i]),
    ];
    bool collect(int i, List<MangaSummary> found) {
      var good = false;
      for (final m in found) {
        if (picked[i].ref.id == entry.sourceId && m.url == entry.mangaUrl) {
          continue;
        }
        final t = match.titleScore(MangaFacts(title: m.title));
        if (t < minTitleScore) continue;
        if (hits.any((h) => h.rank == i && h.manga.url == m.url)) continue;
        hits.add(_Hit(picked[i], i, m, t, hits.length));
        good |= t >= enough;
      }
      return good;
    }

    await runPooled([for (var i = 0; i < picked.length; i++) i], concurrency, (
      i,
    ) async {
      final source = picked[i];
      try {
        if (!collect(i, await _search(source, query ?? entry.title)) &&
            query == null) {
          final (details, _) = await ownFacts;
          match = SameManga(wanted.withDetails(details));
          for (final alt in match.wanted.altTitles.take(maxAltQueries)) {
            if (collect(i, await _search(source, alt))) break;
          }
        }
        final any = hits.any((h) => h.rank == i);
        states[i] = any ? LaneState.found : LaneState.empty;
      } on Object catch (e) {
        searchError ??= e;
        states[i] = LaneState.failed;
      }
      _sortHits(hits);
      onUpdate?.call(
        EntryCandidates(
          wanted: wanted,
          lanes: lanes(),
          best: [
            for (final h in hits.take(maxCandidates))
              MigrationCandidate(
                source: h.source,
                manga: h.manga,
                score: match.score(MangaFacts(title: h.manga.title)),
                rank: h.rank,
              ),
          ],
          searchError: searchError,
        ),
      );
    });
    final (ownDetails, ownChapters) = await ownFacts;
    wanted = wanted.withDetails(ownDetails, chapters: countOf(ownChapters));
    match = SameManga(wanted);
    _sortHits(hits);
    final kept = hits.take(maxCandidates).toList();
    final best = List<MigrationCandidate?>.filled(kept.length, null);
    await runPooled([for (var j = 0; j < kept.length; j++) j], concurrency, (
      j,
    ) async {
      final h = kept[j];
      final details = j < detailedHits
          ? await _detailsOf(h.source, h.manga.url)
          : null;
      final chapters = await _chaptersOf(h.source, h.manga.url);
      best[j] = MigrationCandidate(
        source: h.source,
        manga: h.manga,
        score: match.score(
          MangaFacts(title: h.manga.title)
              .withDetails(details, chapters: countOf(chapters)),
        ),
        rank: h.rank,
        chapters: countOf(chapters),
        newest: newestOf(chapters),
        description: details?.description,
        previewChapterUrl: firstOf(chapters)?.url,
      );
    });
    return EntryCandidates(
      wanted: wanted,
      lanes: lanes(),
      best: best.nonNulls.toList()..sort(MigrationCandidate.compare),
      ownChapters: countOf(ownChapters),
      ownNewest: newestOf(ownChapters),
      searchError: searchError,
    );
  }

  static void _sortHits(List<_Hit> hits) => hits.sort((a, b) {
    final byTitle = b.title.compareTo(a.title);
    if (byTitle != 0) return byTitle;
    final byRank = a.rank.compareTo(b.rank);
    return byRank != 0 ? byRank : a.order.compareTo(b.order);
  });

  static String _key(MangaSource s, String v) => '${s.ref.id}\u0000$v';

  Future<List<MangaSummary>> _search(MangaSource s, String q) =>
      _searches[_key(s, q)] ??= _ask(
        s,
        () => s.search(q, 1),
      ).then((p) => p.items);

  Future<MangaDetails?> _detailsOf(
    MangaSource s,
    String url, {
    bool own = false,
  }) => _details[_key(s, url)] ??= _orNull(
    _ask(s, () => s.details(url), own: own),
  );

  Future<List<ChapterInfo>?> _chaptersOf(
    MangaSource s,
    String url, {
    bool own = false,
  }) => _chapters[_key(s, url)] ??= _orNull(
    _ask(s, () => s.chapters(url), own: own),
  );

  Future<T> _ask<T>(
    MangaSource s,
    Future<T> Function() call, {
    bool own = false,
  }) async {
    _throwIfBlocked(s);
    if (ownTurn case final turn? when own) {
      await turn(s.ref.id);
      return await _send(s, () => runAsAhead(call));
    }
    final quiet = this.quiet;
    if (quiet == null) return await _send(s, call);
    return await quiet.run(() => _send(s, call));
  }

  void _throwIfBlocked(MangaSource s) {
    if (_blocked[s.ref.id] case final error?) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  Future<T> _send<T>(MangaSource s, Future<T> Function() call) async {
    // Again: it may have refused another request during the wait for quiet.
    _throwIfBlocked(s);
    if (_stopped) throw StateError('stopped');
    try {
      return await call().timeout(timeout);
    } on Object catch (e) {
      if (isBlockedError(e)) _blocked[s.ref.id] = e;
      onError?.call(e);
      rethrow;
    }
  }

  static Future<T?> _orNull<T>(Future<T> f) async {
    try {
      return await f;
    } on Object {
      return null;
    }
  }
}
