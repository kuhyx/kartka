import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_health_lookup.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/migration/auto/auto_migrator.dart';
import 'package:kartka/migration/better/better_match.dart';
import 'package:kartka/migration/candidates/migration_candidate.dart';
import 'package:kartka/migration/same_manga.dart';
import 'package:kartka/source_health/model/source_health_record.dart';

import '../fakes.dart';

final _a = ScriptedSource('a', name: 'A');
final _b = ScriptedSource('b', name: 'B');

MigrationCandidate _c(
  String id, {
  double score = 0.9,
  int? chapters = 10,
  DateTime? newest,
}) => MigrationCandidate(
  source: id == 'a' ? _a : _b,
  manga: MangaSummary(sourceId: id, url: '/$id', title: 'T $id'),
  score: score,
  rank: 0,
  chapters: chapters,
  newest: newest,
);

EntryCandidates _found(
  List<MigrationCandidate> best, {
  List<LaneState> lanes = const [LaneState.found],
  MangaFacts wanted = const MangaFacts(title: 'T'),
}) => EntryCandidates(
  wanted: wanted,
  lanes: [for (final s in lanes) (source: _a, state: s)],
  best: best,
);

LibraryEntry _entry(String source, String title) => LibraryEntry(
  key: mangaKeyOf(source, '/$title'),
  sourceId: source,
  mangaUrl: '/$title',
  title: title,
  addedAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2025),
);

void main() {
  group('pickTarget', () {
    test('the strong match with the most chapters wins', () {
      final pick = pickTarget(
        _found([_c('a', score: 0.95), _c('b', chapters: 40)]),
      );
      expect((pick as AutoMove).to.source.ref.id, 'b');
    });

    test('equal counts go to the newest upload', () {
      final pick = pickTarget(
        _found([
          _c('a', newest: DateTime.utc(2026)),
          _c('b', newest: DateTime.utc(2026, 6)),
        ]),
      );
      expect((pick as AutoMove).to.source.ref.id, 'b');
    });

    test('a full tie keeps the matcher order', () {
      final pick = pickTarget(_found([_c('b'), _c('a')]));
      expect((pick as AutoMove).to.source.ref.id, 'b');
    });

    test('a weak match never moves, however many chapters', () {
      final pick = pickTarget(
        _found([
          _c('a', score: titleOnlyMatch - 0.01, chapters: 500),
        ], wanted: const MangaFacts(title: 'T', authors: ['X'])),
      );
      expect((pick as AutoMiss).cause, 'only weak matches');
      expect(pick.detail, contains('A "T a" 0.765 ch=500'));
      expect(pick.detail, contains('known: authors'));
    });

    test('a score at the bar moves, though its sum rounds below', () {
      // Title, synopsis and count agree, the authors do not: 0.45 + 0 +
      // 0.25 + 0.1, which sums to 0.7999999999999999.
      const score = titleWeight * 1 + 0.2 * 0 + 0.25 * 1 + 0.1 * 1;
      expect(score, lessThan(strongMatch));
      final pick = pickTarget(
        _found([
          _c('a', score: score),
        ], wanted: const MangaFacts(title: 'T', authors: ['X'])),
      );
      expect((pick as AutoMove).to.source.ref.id, 'a');
    });

    test('a strong match beats a fallback one with more chapters', () {
      const known = MangaFacts(title: 'T', authors: ['X']);
      final strong = pickTarget(
        _found([
          _c('a', score: titleOnlyMatch, chapters: 90),
          _c('b'),
        ], wanted: known),
      );
      expect((strong as AutoMove).to.source.ref.id, 'b');
      // With none strong, an exact title, a fair count and nothing
      // against it (the hit lists no authors) still moves.
      final fallback = pickTarget(
        _found([_c('a', score: titleOnlyMatch, chapters: 9)], wanted: known),
      );
      expect((fallback as AutoMove).to.source.ref.id, 'a');
    });

    test('a title-only entry moves on an exact title and count', () {
      const wanted = MangaFacts(title: 'Room 999', chapters: 9);
      final score = const SameManga(wanted)
          .score(const MangaFacts(title: 'Room 999', chapters: 9));
      final pick = pickTarget(
        _found([_c('a', score: score, chapters: 9)], wanted: wanted),
      );
      expect((pick as AutoMove).to.source.ref.id, 'a');
    });

    test('a title-only entry stays on a near title or a far count', () {
      const wanted = MangaFacts(title: 'Room 999', chapters: 9);
      for (final hit in const [
        MangaFacts(title: 'Room 998', chapters: 9),
        MangaFacts(title: 'Room 999', chapters: 40),
      ]) {
        final score = const SameManga(wanted).score(hit);
        final pick = pickTarget(
          _found([
            _c('a', score: score, chapters: hit.chapters),
          ], wanted: wanted),
        );
        expect((pick as AutoMiss).cause, 'only weak matches', reason: '$hit');
        expect(pick.detail, contains('known: chapters=9'));
      }
    });

    test('strong matches without chapters are a miss', () {
      final pick = pickTarget(_found([_c('a', chapters: 0), _c('b')]));
      expect((pick as AutoMove).to.source.ref.id, 'b');
      final none = pickTarget(_found([_c('a', chapters: null)]));
      expect((none as AutoMiss).cause, 'strong matches list no chapters');
    });

    test('names the cause of an empty result', () {
      String cause(EntryCandidates f) => (pickTarget(f) as AutoMiss).cause;
      expect(cause(_found([], lanes: [])), 'no healthy source to search');
      expect(
        cause(_found([], lanes: [LaneState.failed, LaneState.failed])),
        'every search failed',
      );
      expect(
        cause(_found([], lanes: [LaneState.failed, LaneState.empty])),
        'no title match on any source',
      );
    });

    test('describes lanes and what was known', () {
      final d = describe(
        _found(
          [],
          lanes: [LaneState.empty],
          wanted: const MangaFacts(
            title: 'T',
            authors: ['X'],
            description: 'd',
            chapters: 3,
            readChapter: 2,
          ),
        ),
      );
      expect(
        d,
        'lanes: A=empty | best: none | known: '
        'authors,description,chapters=3,read=2.0',
      );
    });
  });

  group('planAutoMigration', () {
    const keep = SourceHealthRecord(
      id: 'keep',
      name: 'Keep',
      rank: 1,
      verdict: HealthVerdict.keep,
    );
    const cut = SourceHealthRecord(
      id: 'cut',
      name: 'Cut',
      rank: 5,
      verdict: HealthVerdict.cut,
    );
    final installed = {
      'keep': ScriptedSource('keep'),
      'cut': ScriptedSource('cut'),
      'suwayomi:1': ScriptedSource('suwayomi:1'),
    };

    test('no-source entries first, then the rest in library order', () {
      final plan = planAutoMigration(
        entries: [
          _entry('cut', 'one'),
          _entry('keep', 'fine'),
          _entry('gone', 'two'),
          _entry('cut', 'three'),
          _entry('gone', 'four'),
        ],
        records: const [keep, cut],
        installed: installed,
        flagOf: (_) => null,
      );
      expect(
        [for (final i in plan.items) (i.entry.title, i.reason)],
        [
          ('two', MoveReason.notInstalled),
          ('four', MoveReason.notInstalled),
          ('one', MoveReason.cut),
          ('three', MoveReason.cut),
        ],
      );
      expect([for (final t in plan.targets) t.ref.id], ['keep']);
    });

    test('a suwayomi entry stays while the server lists nothing', () {
      final plan = planAutoMigration(
        entries: [_entry('suwayomi:9', 'x')],
        records: const [keep],
        installed: {'keep': ScriptedSource('keep')},
        flagOf: (_) => null,
      );
      expect(plan.items, isEmpty);
    });

    test('mostLookMissing flags a mostly uninstalled library', () {
      List<AutoItem> gone(int n) => [
        for (var i = 0; i < n; i++)
          (entry: _entry('gone', '$i'), reason: MoveReason.notInstalled),
      ];
      expect(mostLookMissing(gone(11), 20), 11);
      expect(mostLookMissing(gone(10), 12), isNull);
      expect(mostLookMissing(gone(11), 22), isNull);
    });
  });
}
