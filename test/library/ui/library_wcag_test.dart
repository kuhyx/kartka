// WCAG 2.2 AAA on the library, its states and the categories screen.
import '../../helpers/spoken_icon.dart';

import 'package:material_ui/material_ui.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/models/models.dart';

import '../support/fakes.dart';
import 'harness.dart';

const _a = 'mangadex|/manga/aaa';

Future<Fakes> _seed() async {
  final f = Fakes();
  final lib = f.deps.repos.library;
  await lib.upsert(entry('/manga/aaa', title: 'Akira', addedDays: 1));
  await lib.upsert(entry('/manga/bbb', title: 'Berserk'));
  await f.deps.repos.categories.upsert(
    Category(id: 'x', name: 'Reading', order: 0, updatedAt: t0),
  );
  return f;
}

void main() {
  testWidgets('empty library', (tester) async {
    await pumpLibrary(tester, Fakes().deps);
    await expectWcagAaa(tester);
  });

  testWidgets('grid, selection, and the search field', (tester) async {
    final f = await _seed();
    await pumpLibrary(tester, f.deps);
    f.unread.emit(_a, 7);
    f.sources.emit(['suwayomi:1']);
    await tester.pumpAndSettle();
    await expectWcagAaa(tester);
    await tester.longPress(find.text('Akira'));
    await tester.pumpAndSettle();
    await expectWcagAaa(tester);
  });

  testWidgets('categories, and none yet', (tester) async {
    final router = await pumpLibrary(tester, (await _seed()).deps);
    router.go('/library/categories');
    await tester.pumpAndSettle();
    await expectWcagAaa(tester);
  });

  testWidgets('no categories yet, and naming one', (tester) async {
    final router = await pumpLibrary(tester, Fakes().deps);
    router.go('/library/categories');
    await tester.pumpAndSettle();
    await expectWcagAaa(tester);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await expectWcagAaa(tester);
  });

  testWidgets('the sort and filter sheet', (tester) async {
    await pumpLibrary(tester, (await _seed()).deps);
    await tester.tap(spokenIcon('Sort and filter'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsWidgets);
    await expectWcagAaa(tester);
  });

  testWidgets('the category picker of a selection', (tester) async {
    await pumpLibrary(tester, (await _seed()).deps);
    await tester.longPress(find.text('Akira'));
    await tester.pumpAndSettle();
    await tester.tap(spokenIcon('Set categories'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsWidgets);
    await expectWcagAaa(tester);
  });
}
