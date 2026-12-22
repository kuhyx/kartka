// coverage:ignore-file
// The browser calls of the public build's entry point (lib/site/main_site.dart):
// thin wrappers over `window` and IndexedDB, only there to be called.
import 'dart:async';
import 'dart:developer' show log;
import 'dart:js_interop';

import 'package:web/web.dart' as web;

export 'package:idb_shim/idb_browser.dart' show idbFactoryBrowser;

/// Whether the main pointer is a finger.
bool get hasTouchPointer => web.window.matchMedia('(pointer: coarse)').matches;

/// Asks the browser not to evict the visitor's library; refusal is fine.
void keepStorage() => unawaited(
  web.window.navigator.storage.persist().toDart.then<void>(
    (_) {},
    onError: (Object e) => log('storage not persisted', error: e),
  ),
);
