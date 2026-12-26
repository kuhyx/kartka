import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/migration/auto/auto_pick.dart';
import 'package:kartka/migration/auto/auto_plan.dart';
import 'package:kartka/migration/candidates/candidate_finder.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/same_manga.dart';

/// Where the entries of one automatic run could move: a search of the
/// plan's healthy targets and, for an entry whose own source lists no
/// chapter any more, of its cut spares too. A cut source is a poor home, but
/// an entry with nothing to read has none at all: 12 manga taken down from
/// MangaDex opened nowhere, two of them whole on a spare (bcf6a474).
class AutoSearch {
  /// Searches the sources of [plan], each request at most [timeout] and
  /// only while the user is [quiet].
  new(AutoPlan plan, {required Duration timeout, UserQuiet? quiet})
    : _targets = CandidateFinder(
        plan.targets,
        timeout: timeout,
        quiet: quiet,
        detailedHits: maxCandidates,
      ),
      _spares = CandidateFinder(
        plan.spares,
        timeout: timeout,
        quiet: quiet,
        detailedHits: maxCandidates,
        maxSources: plan.spares.length,
      );

  final CandidateFinder _targets;
  final CandidateFinder _spares;

  /// The alternatives of [entry], as [CandidateFinder.find] gives them: the
  /// spares' only when they have a sure one and the targets have none.
  Future<EntryCandidates> find(
    LibraryEntry entry, {
    MangaSource? own,
    double? readChapter,
    DupeFacts? stored,
    MangaFacts? known,
  }) async {
    Future<EntryCandidates> search(CandidateFinder finder) => finder.find(
      entry,
      own: own,
      readChapter: readChapter,
      storedDetails: stored?.details,
      storedChapters: stored?.chapters,
      known: known,
    );
    final found = await search(_targets);
    if (found.ownChapters != 0 || sureTargets(found).isNotEmpty) return found;
    final spare = await search(_spares);
    return sureTargets(spare).isEmpty ? found : spare;
  }
}
