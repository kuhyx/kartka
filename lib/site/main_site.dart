// coverage:ignore-file
// Entry point of the public browser build (kuhy.duckdns.org/apps/kartka/):
// the local-files parts of the app over stores in the visitor's browser. No
// wrapper, no sync, no error reports, no online sources. Thin wiring: the
// pieces are tested on their own.
import 'dart:async';
import 'dart:developer' show log;
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/browse/browse_feature.dart';
import 'package:kartka/library/library_feature.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/platform/platform.dart';
import 'package:kartka/platform/plugin_file_picker.dart';
import 'package:kartka/platform/web/idb_key_value_store.dart';
import 'package:kartka/platform/web/web_directory_picker.dart';
import 'package:kartka/reader/reader_feature.dart';
import 'package:kartka/site/idb_blob_store.dart';
import 'package:kartka/site/sample_pages.dart';
import 'package:kartka/site/shelve_imports.dart';
import 'package:kartka/site/site_file_picker.dart';
import 'package:kartka/site/site_stubs.dart';
import 'package:kartka/sources/local/local_feature.dart';
import 'package:kartka/sources/local/local_library.dart';
import 'package:web/web.dart' as web;

/// Set once the sample has been offered, so deleting it sticks.
const _seededKey = 'site.seeded';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final blobs = await IdbBlobStore.open(idbFactoryBrowser);
  final platform = KartkaPlatform(
    http: NoNetworkHttp(),
    blobs: blobs,
    diagnostics: MemoryBlobStore(),
    kv: await IdbKeyValueStore.open(idbFactoryBrowser),
    secrets: MemoryKeyValueStore(),
    filePicker: SiteFilePicker(
      PluginFilePicker(pickDirectory: pickWebDirectory),
      touch: web.window.matchMedia('(pointer: coarse)').matches,
    ),
    oauth: const NoOAuth(),
  );
  final registry = KartkaRegistry.build(platform, [
    libraryFeature,
    localFeature,
    browseFeature,
    readerFeature,
  ]);
  await _prepareShelf(registry, platform);
  runApp(KartkaApp(registry: registry, platform: platform));
  // Ask the browser not to evict the visitor's library; refusal is fine.
  unawaited(
    web.window.navigator.storage.persist().toDart.then<void>(
      (_) {},
      onError: (Object e) => log('storage not persisted', error: e),
    ),
  );
}

Future<void> _prepareShelf(
  KartkaRegistry registry,
  KartkaPlatform platform,
) async {
  final local = registry.maybe<LocalLibrary>()!;
  final shelf = registry.maybe<LibraryRepositories>()!.library;
  await shelveImports(local, shelf);
  if (await platform.kv.get(_seededKey) != null) return;
  try {
    await local.importFiles(await samplePages());
    await platform.kv.set(_seededKey, '1');
  } on Object catch (e) {
    // A full or refused store must not stop the app from opening.
    log('sample not stored', error: e, level: 900);
  }
}
