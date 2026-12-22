import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/file_picker.dart';
import 'package:kartka/site/site_file_picker.dart';

class _Picker implements FilePicker {
  List<String>? extensions;
  final image = PickedFile(name: '1.png', read: () async => Uint8List(0));

  @override
  Future<List<PickedFile>> pickFiles({
    List<String> extensions = const ['cbz', 'zip'],
    bool multiple = false,
  }) async {
    this.extensions = extensions;
    return [image];
  }

  @override
  Future<List<PickedFile>> pickDirectory() async => const [];
}

void main() {
  test('with a mouse both options go to the real picker', () async {
    final inner = _Picker();
    final picker = SiteFilePicker(inner, touch: false);
    expect(await picker.pickDirectory(), isEmpty);
    await picker.pickFiles();
    expect(inner.extensions, ['cbz', 'zip']);
  });

  test('on touch the folder option makes a chapter of pictures', () async {
    final inner = _Picker();
    final picker = SiteFilePicker(
      inner,
      touch: true,
      clock: () => DateTime(2026, 1, 2, 3, 4, 5),
    );
    final picked = await picker.pickDirectory();
    expect(inner.extensions, imageExtensions);
    expect(picked.single.relativePath, 'Images/2026-01-02 03.04.05/1.png');
  });
}
