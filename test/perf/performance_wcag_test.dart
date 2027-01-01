// WCAG 2.2 AAA on the performance screen: nothing measured, and with rows.
import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/perf/jank_tracker.dart';
import 'package:kartka/perf/performance_screen.dart';
import 'package:kartka/platform/memory/memory_platform.dart';
import 'package:material_ui/material_ui.dart';

import 'frames.dart';

void main() {
  for (final (name, measured) in [('nothing yet', false), ('rows', true)]) {
    testWidgets(name, (tester) async {
      final tracker = JankTracker(
        log: DiagnosticsLog(memoryPlatform().diagnostics),
        attach: false,
        refreshRate: () => 60,
      );
      addTearDown(tracker.dispose);
      if (measured) {
        tracker
          ..screenChanged('/read/:sourceId/:mangaUrl/:chapterUrl')
          ..onTimings([frame(40), frame(3)]);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          home: PerformanceScreen(tracker: tracker),
        ),
      );
      await expectWcagAaa(tester);
    });
  }
}
