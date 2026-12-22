import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/site/sample_pages.dart';
import 'package:kartka/sources/local/local_library.dart';

import '../sources/local/fakes.dart';

void main() {
  testWidgets('the drawn sample imports as one series of two chapters', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final local = LocalLibrary(
        blobs: MemoryBlobStore(),
        kv: MemoryKeyValueStore(),
      );
      final report = await local.importFiles(await samplePages());
      expect(report.chapters, 2);
      expect((await local.load()).manga.single.title, sampleTitle);
    });
  });
}
