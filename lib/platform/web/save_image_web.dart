// coverage:ignore-file
// Browser-only DOM glue; exercised by the web build, not the VM test runner.
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Downloads [bytes] as [name] through the browser; answers the folder.
Future<String> saveImageFile(String name, String mime, Uint8List bytes) async {
  final url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime)),
  );
  web.HTMLAnchorElement()
    ..href = url
    ..download = name
    ..click();
  // The download reads the URL after click() returns.
  Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  return 'Downloads';
}
