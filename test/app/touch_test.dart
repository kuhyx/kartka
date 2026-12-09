import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/registry.dart';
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
}
