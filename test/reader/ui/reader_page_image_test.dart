import 'dart:async';
import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/reader/ui/reader_page_image.dart';
import 'package:kartka/reader/ui/zoomable_page.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/spoken_icon.dart';
import '../support/fakes.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Future<Uint8List> bytes, {
    VoidCallback? onRetry,
    bool fitWidth = false,
    Uint8List? initial,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ReaderPageImage(
          bytes: bytes,
          pageNumber: 3,
          onRetry: onRetry ?? () {},
          fitWidth: fitWidth,
          initial: initial,
        ),
      ),
    ),
  );

  testWidgets('shows progress, then the image', (tester) async {
    final done = Completer<Uint8List>();
    await pump(tester, done.future);
    expect(find.byType(AppProgress), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    done.complete(onePixelPng);
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
  });

  testWidgets('webtoon pages fit the width', (tester) async {
    await pump(tester, Future.value(onePixelPng), fitWidth: true);
    await tester.pump();
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.fitWidth);
  });

  testWidgets('a webtoon page keeps its height until it is decoded', (
    tester,
  ) async {
    imageCache
      ..clear()
      ..clearLiveImages();
    Future<void> show({required bool zoomed}) => tester.pumpWidget(
      MaterialApp(
        home: ZoomScope(
          zoomed: zoomed,
          child: ListView(
            children: [
              ReaderPageImage(
                bytes: Completer<Uint8List>().future,
                pageNumber: 1,
                onRetry: () {},
                fitWidth: true,
                initial: onePixelPng,
              ),
            ],
          ),
        ),
      ),
    );
    await show(zoomed: false);
    double height() => tester.getSize(find.byType(ReaderPageImage)).height;
    expect(height(), closeTo(800 / 0.7, 1), reason: 'as while it loads');
    for (var i = 0; i < 100 && height() != 800; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(height(), 800, reason: 'its own shape');
    await show(zoomed: true);
    expect(height(), 800, reason: 'the picture stays up for the new decode');
  });

  testWidgets('errors offer a retry', (tester) async {
    var retried = 0;
    final failing = Completer<Uint8List>();
    await pump(tester, failing.future, onRetry: () => retried++);
    failing.completeError(StateError('offline'));
    await tester.pump();
    expect(find.textContaining('offline'), findsOneWidget);
    expect(spokenIcon('Page failed'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(spokenIcon('Retry'));
    expect(retried, 1);
  });

  testWidgets('undecodable bytes offer a retry too', (tester) async {
    await pump(tester, Future.value(Uint8List.fromList([1, 2, 3])));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(spokenIcon('Retry'), findsOneWidget);
  });

  testWidgets('bytes already loaded show on the first frame', (tester) async {
    await pump(tester, Completer<Uint8List>().future, initial: onePixelPng);
    expect(find.byType(AppProgress), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });
}
