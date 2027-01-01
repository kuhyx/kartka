import 'package:design_system/testing.dart';

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/sources/local/import_local_tile.dart';
import 'package:kartka/sources/local/local_library.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';
import 'zip_builder.dart';

void main() {
  late FakeFilePicker picker;
  late LocalLibrary library;

  setUp(() => picker = FakeFilePicker());

  // The library is built inside the test body: futures created in setUp
  // belong to the real zone and never complete under the widget tester's
  // fake async, which would hang pumpAndSettle on the spinner.
  Future<void> pump(WidgetTester tester, {BlobStore? blobs}) {
    library = LocalLibrary(
      blobs: blobs ?? MemoryBlobStore(),
      kv: MemoryKeyValueStore(),
    );
    return tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: Scaffold(
          body: ImportLocalTile(library: library, picker: picker),
        ),
      ),
    );
  }

  Future<void> choose(WidgetTester tester, String option) async {
    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Import local files'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(option));
    await tester.pumpAndSettle();
  }

  final cbz = buildZip({
    'ComicInfo.xml': comicInfoXml(series: 'Saga', number: '1'),
    '1.jpg': tinyPng,
  });

  testWidgets('archives: picks cbz/zip and reports the import', (t) async {
    picker = FakeFilePicker(files: [picked('saga.cbz', cbz)]);
    await pump(t);
    await choose(t, 'CBZ / ZIP archives');
    expect(picker.lastExtensions, ['cbz', 'zip']);
    expect(find.bySemanticsLabel(_oneChapter), findsOneWidget);
    expect((await library.load()).manga.single.title, 'Saga');
  });

  testWidgets('folder: picks a directory', (t) async {
    picker = FakeFilePicker(
      directory: [picked('1.jpg', tinyPng, relativePath: 'Saga/Ch 1/1.jpg')],
    );
    await pump(t);
    await choose(t, 'Folder of images');
    expect(picker.lastExtensions, isNull);
    expect(find.bySemanticsLabel(_oneChapter), findsOneWidget);
  });

  testWidgets('cancelled pick does nothing', (t) async {
    await pump(t);
    await choose(t, 'Folder of images');
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('dismissing the chooser does nothing', (t) async {
    await pump(t);
    await t.tap(find.byType(ListTile));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(picker.lastExtensions, isNull);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('unreadable files show an error', (t) async {
    picker = FakeFilePicker(
      files: [
        picked('bad.cbz', [1, 2, 3]),
      ],
    );
    await pump(t);
    await choose(t, 'CBZ / ZIP archives');
    expect(find.bySemanticsLabel(RegExp('1 failed')), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.text('0'), findsNWidgets(2)); // No chapters, no manga.
  });

  testWidgets('storage failure shows an error and re-enables', (t) async {
    picker = FakeFilePicker(files: [picked('saga.cbz', cbz)]);
    await pump(t, blobs: _FullBlobs());
    await choose(t, 'CBZ / ZIP archives');
    expect(find.textContaining('disk full'), findsOneWidget);
    final tile = t.widget<ListTile>(find.byType(ListTile));
    expect(tile.enabled, isTrue);
  });

  testWidgets('shows progress and disables the tile meanwhile', (t) async {
    final gate = Completer<Uint8List>();
    picker = FakeFilePicker(
      files: [PickedFile(name: 'saga.cbz', read: () => gate.future)],
    );
    await pump(t);
    await t.tap(find.byType(ListTile));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('CBZ / ZIP archives'));
    await t.pump();
    expect(find.byType(AppProgress), findsOneWidget);
    // The closing dialog's own tiles are still in the tree on this frame.
    final tile = find.descendant(
      of: find.byType(ImportLocalTile),
      matching: find.byType(ListTile),
    );
    expect(t.widget<ListTile>(tile).enabled, isFalse);
    gate.complete(cbz);
    await t.pumpAndSettle();
    expect(find.byType(AppProgress), findsNothing);
    expect(find.bySemanticsLabel(_oneChapter), findsOneWidget);
  });

  testWidgets('WCAG 2.2 AAA: the tile and its choices', (t) async {
    await pump(t);
    await expectWcagAaa(t);
    await t.tap(find.byType(ListTile));
    await t.pumpAndSettle();
    await expectWcagAaa(t);
  });
}

const _oneChapter = 'Imported 1 chapter into 1 manga';

class _FullBlobs extends MemoryBlobStore {
  @override
  Future<void> put(String key, Uint8List bytes) async =>
      throw StateError('disk full');
}
