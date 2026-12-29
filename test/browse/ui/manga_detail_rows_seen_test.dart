import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/core/models/models.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes.dart';
import 'harness.dart';

const _url = '/m/1';
final MangaKey _key = mangaKeyOf('mangadex', _url);

/// The unread chapters whose row shows at least a pixel, top to bottom.
List<String> _visible(WidgetTester t) {
  final screen = t.getRect(find.byType(CustomScrollView));
  final rows = <(double, String)>[];
  for (var n = 1; n <= 60; n++) {
    final row = find.byKey(ValueKey('chapter-/c/$n'));
    if (row.evaluate().isEmpty) continue;
    if (find.byKey(ValueKey('unread-dot-/c/$n')).evaluate().isEmpty) continue;
    final at = t.getRect(row);
    if (at.top < screen.bottom && at.bottom > screen.top) {
      rows.add((at.top, '/c/$n'));
    }
  }
  rows.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, url) in rows) url];
}

/// Rows past the first 20 are fetched ahead once they are on screen: the
/// slots must hear which ones (0e89adae).
void main() {
  testWidgets('a stop of the list names the unread rows on screen', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final h = Harness(
      sources: [
        FakeSource(
          'mangadex',
          chapters: [
            for (var n = 60; n >= 1; n--)
              ChapterInfo(url: '/c/$n', name: 'Ch. $n', number: n.toDouble()),
          ],
        ),
      ],
    );
    await h.progress.markRead(_key, '/c/25');
    await h.pump(t, const SizedBox(), at: mangaRoute('mangadex', _url));
    expect(h.slot.seen, isEmpty, reason: 'nothing moved yet');

    await t.drag(find.byType(CustomScrollView), const Offset(0, -1900));
    await t.pumpAndSettle();
    final onScreen = _visible(t);
    expect(onScreen.length, inInclusiveRange(8, 16));
    expect(onScreen, isNot(contains('/c/60')));
    expect(h.slot.seen.last, onScreen);

    await t.drag(find.byType(CustomScrollView), const Offset(0, 3000));
    await t.pumpAndSettle();
    expect(h.slot.seen.last.first, '/c/60');
    expect(h.slot.seen.last, _visible(t));
  });
}
