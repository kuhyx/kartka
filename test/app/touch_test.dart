import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/platform/memory/memory_extension_runtime.dart';
import 'package:kartka/platform/memory/memory_platform.dart';

void main() {
  testWidgets(
    'a finger down tells the extension host, twice a second at most',
    (tester) async {
      final runtime = FakeExtensionRuntime();
      final platform = memoryPlatform(extensions: runtime);
      final registry = KartkaRegistry.build(platform, const []);
      await tester.pumpWidget(
        KartkaApp(registry: registry, platform: platform),
      );
      await tester.pumpAndSettle();
      int touches() => runtime.calls.where((c) => c.$1 == 'touch').length;

      await tester.tapAt(const Offset(5, 5));
      await tester.tapAt(const Offset(6, 6));
      expect(touches(), 1);

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await tester.tapAt(const Offset(7, 7));
      expect(touches(), 2);
    },
  );

  testWidgets('a finger down or coming back holds background searches back', (
    tester,
  ) async {
    var now = DateTime.utc(2026);
    final quiet = UserQuiet(now: () => now);
    final platform = memoryPlatform();
    final registry = KartkaRegistry.build(platform, [
      (_) => KartkaFeature(id: 'quiet', services: [quiet]),
    ]);
    await tester.pumpWidget(KartkaApp(registry: registry, platform: platform));
    await tester.pumpAndSettle();
    Future<bool> goesNow() async {
      // Past the least gap between two starts: only a touch holds it now.
      now = now.add(quiet.gap);
      var ran = false;
      final run = quiet.run(() async => ran = true);
      await tester.pump();
      final went = ran;
      now = now.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      await run;
      return went;
    }

    now = now.add(const Duration(seconds: 10));
    expect(await goesNow(), isTrue);
    await tester.tapAt(const Offset(5, 5));
    expect(await goesNow(), isFalse);
    expect(await goesNow(), isTrue);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    expect(await goesNow(), isFalse);
  });
}
