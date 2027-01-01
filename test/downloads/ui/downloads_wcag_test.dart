// WCAG 2.2 AAA on the downloads screen: empty, and with a queue.
import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/downloads/download_service.dart';
import 'package:kartka/downloads/ui/downloads_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes.dart';
import '../service_harness.dart';

Future<void> _show(WidgetTester tester, DownloadService s) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: DownloadsScreen(
        service: s,
        titles: Stream.value({mangaKey: 'Berserk'}),
        onOpen: () {},
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('nothing downloaded', (tester) async {
    await _show(tester, Harness().service());
    await expectWcagAaa(tester);
  });

  testWidgets('a queue, running and waiting', (tester) async {
    final h = Harness(loader: FakeLoader(gate: Completer<void>()));
    final s = h.service(maxChapters: 1);
    await s.enqueue(mangaKey, ch1);
    await s.enqueue(mangaKey, ch2);
    await _show(tester, s);
    await expectWcagAaa(tester);
  });
}
