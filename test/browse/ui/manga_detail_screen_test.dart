import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/routes.dart';
import 'package:kartka/core/models/models.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import '../fakes.dart';
import 'harness.dart';

const _url = '/manga/a b?c=1#d';
final MangaKey _key = mangaKeyOf('mangadex', _url);

Future<Harness> _open(WidgetTester t, {bool downloads = true}) async {
  t.view.physicalSize = const Size(1200, 2400);
  addTearDown(t.view.resetPhysicalSize);
  final h = Harness(withDownloads: downloads);
  await h.pump(t, const SizedBox(), at: mangaRoute('mangadex', _url));
  return h;
}

Future<void> _menu(WidgetTester t) async {
  await t.tap(spokenIcon('More'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('shows cover, metadata, description, slot, chapters', (t) async {
    final h = await _open(t);
    expect(find.text('Detail title'), findsOneWidget);
    expect(find.text('Author A'), findsOneWidget);
    expect(spokenIcon('ongoing'), findsOneWidget);
    expect(find.bySemanticsLabel('3 chapters'), findsOneWidget);
    expect(h.slot.opens, [_key]);
    // Newest first in the list.
    expect(
      t.getTopLeft(find.text('Ch. 3')).dy,
      lessThan(t.getTopLeft(find.text('Ch. 1')).dy),
    );
    expect(find.byType(Image), findsWidgets);
    await t.tap(find.byKey(const ValueKey('detail-header')));
    await t.pumpAndSettle();
    expect(h.slot.loads, [_key], reason: 'after the details fetch');
    expect(h.slot.firstUnreads, ['/c/1'], reason: 'what Continue opens');
    expect(h.slot.rows, [
      ['/c/3', '/c/2', '/c/1'],
    ], reason: 'the unread rows, as the list shows them');
    expect(find.text('A long description.'), findsOneWidget);
    expect(find.text('Action · Drama'), findsOneWidget);
    await _menu(t);
    expect(find.text('slot:$_key'), findsOneWidget);
    expect(h.slot.opens, [_key]); // Once per screen, not per menu open.
  });

  testWidgets('add to and remove from the library', (t) async {
    final h = await _open(t);
    await _menu(t);
    await t.tap(find.byKey(const ValueKey('library')));
    await t.pumpAndSettle();
    expect(h.library.entries[_key]?.title, 'Detail title');
    await _menu(t);
    expect(spokenIcon('In library'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('library')));
    await t.pumpAndSettle();
    expect(h.library.entries, isEmpty);
  });

  testWidgets('mark read / unread per chapter', (t) async {
    final h = await _open(t);
    await t.tap(spokenIcon('Mark read').last); // Ch. 1
    await t.pumpAndSettle();
    expect(h.progress.marks[_key], {'/c/1': true});
    expect(spokenIcon('Mark unread'), findsOneWidget);
    await t.tap(spokenIcon('Mark unread'));
    await t.pumpAndSettle();
    expect(h.progress.marks[_key], {'/c/1': false});
  });

  testWidgets('download one, all and unread', (t) async {
    final h = await _open(t);
    await t.tap(spokenIcon('Download').first); // Ch. 3
    await h.progress.markRead(_key, '/c/1');
    await t.pumpAndSettle();
    expect(h.downloads.enqueued, ['/c/3']);
    await _menu(t);
    await t.tap(spokenIcon('Download unread'));
    await t.pumpAndSettle();
    expect(h.downloads.enqueued, ['/c/3', '/c/2', '/c/3']);
    await _menu(t);
    await t.tap(spokenIcon('Download all'));
    await t.pumpAndSettle();
    expect(h.downloads.enqueued, hasLength(6));
  });

  testWidgets('no downloads part: no download buttons', (t) async {
    await _open(t, downloads: false);
    expect(spokenIcon('Download'), findsNothing);
    await _menu(t);
    expect(spokenIcon('Download all'), findsNothing);
  });

  testWidgets('Read opens the first unread chapter', (t) async {
    final h = await _open(t);
    await h.progress.markRead(_key, '/c/1');
    await t.pumpAndSettle();
    await _menu(t);
    await t.tap(find.byKey(const ValueKey('read')));
    await t.pumpAndSettle();
    expect(find.text('reader:/c/2'), findsOneWidget);
  });

  testWidgets('Continue opens the progress chapter', (t) async {
    final h = await _open(t);
    await h.progress.record(
      ReadingProgress(
        key: _key,
        chapterUrl: '/c/2',
        chapterNumber: 2,
        page: 4,
        readAt: DateTime.utc(2026),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('continue')));
    await t.pumpAndSettle();
    expect(find.text('reader:/c/2'), findsOneWidget);
  });

  testWidgets('the progress chapter stays unread with pages read', (t) async {
    final h = await _open(t);
    await h.progress.record(
      ReadingProgress(
        key: _key,
        chapterUrl: '/c/2',
        chapterNumber: 2,
        page: 4,
        readAt: DateTime.utc(2026),
        pageCount: 30,
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('unread-dot-/c/2')), findsOneWidget);
    expect(find.byKey(const ValueKey('unread-dot-/c/1')), findsNothing);
    expect(find.textContaining('5/30'), findsOneWidget);
  });

  testWidgets('tapping a chapter opens the reader', (t) async {
    await _open(t);
    await t.tap(find.text('Ch. 3'));
    await t.pumpAndSettle();
    expect(find.text('reader:/c/3'), findsOneWidget);
  });

  testWidgets('a failing load offers Retry; Refresh reloads', (t) async {
    final src = FakeSource('mangadex')..failWith = StateError('down');
    final h = Harness(sources: [src], withCovers: false);
    await h.pump(t, const SizedBox(), at: mangaRoute('mangadex', _url));
    expect(spokenIcon('Could not load'), findsOneWidget);
    expect(find.text('Bad state: down'), findsOneWidget);
    src.failWith = null;
    await t.tap(spokenIcon('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Detail title'), findsOneWidget);
    await t.tap(spokenIcon('Refresh'));
    await t.pumpAndSettle();
    // Refresh re-fetches the chapter list only; details stay as loaded.
    expect(src.calls.where((c) => c.startsWith('details')), hasLength(2));
    expect(src.calls.where((c) => c.startsWith('chapters')), hasLength(3));
  });

  testWidgets('a source id with no MangaSource shows unavailable', (t) async {
    final h = Harness();
    await h.pump(t, const SizedBox(), at: mangaRoute('sy-builtin:42', _url));
    expect(spokenIcon('Source unavailable'), findsOneWidget);
    expect(find.text('sy-builtin:42'), findsOneWidget);
    expect(spokenIcon('Could not load'), findsNothing);
    // It can appear later (e.g. a plugin installed): Retry picks it up.
    h.provider.controller.add([FakeSource('sy-builtin:42')]);
    await t.tap(spokenIcon('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Detail title'), findsOneWidget);
  });

  testWidgets('WCAG 2.2 AAA: details and the menu', (t) async {
    await _open(t);
    await expectWcagAaa(t);
    await t.tap(find.byKey(const ValueKey('detail-header')));
    await t.pumpAndSettle();
    await expectWcagAaa(t);
    await _menu(t);
    final fab = find.byType(FloatingActionButton);
    final menu = find.byType(MenuItemButton);
    expect(
      t
          .getRect(menu.first)
          .expandToInclude(t.getRect(menu.last))
          .overlaps(t.getRect(fab)),
      isTrue,
    );
    await expectWcagAaa(
      t,
      except: {fab: 'lies under the open menu, audited above without it'},
    );
  });

  testWidgets('WCAG 2.2 AAA: failed and unavailable', (t) async {
    final src = FakeSource('mangadex')..failWith = StateError('down');
    final h = Harness(sources: [src], withCovers: false);
    await h.pump(t, const SizedBox(), at: mangaRoute('mangadex', _url));
    await expectWcagAaa(t);
    final other = Harness();
    await other.pump(
      t,
      const SizedBox(),
      at: mangaRoute('sy-builtin:42', _url),
    );
    await expectWcagAaa(t);
  });
}
