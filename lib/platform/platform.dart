import 'package:kartka/platform/background_job.dart';
import 'package:kartka/platform/blob_store.dart';
import 'package:kartka/platform/browser_engine.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/file_picker.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/platform/oauth_redirect.dart';

export 'background_job.dart';
export 'blob_store.dart';
export 'browser_engine.dart';
export 'extension_runtime.dart';
export 'file_picker.dart';
export 'http_client.dart';
export 'image_headers.dart';
export 'key_value_store.dart';
export 'oauth_redirect.dart';
export 'page_image.dart';

/// Every platform service, bundled so features take one argument.
///
/// Built by `createPlatform()` (`lib/platform/create_platform.dart`), which
/// picks the io (Android) or web implementations by conditional import.
/// Tests build one from the in-memory fakes in `lib/platform/memory/`.
class KartkaPlatform {
  /// Bundles the given services.
  const new({
    required this.http,
    required this.blobs,
    required this.kv,
    required this.secrets,
    required this.filePicker,
    required this.oauth,
    required this.diagnostics,
    this.browser = const UnavailableBrowser(),
    this.cache,
    this.keep,
    this.extensions,
    this.job,
  });

  /// Network client (direct on Android, `/proxy` on web).
  final KartkaHttp http;

  /// Downloaded pages and covers.
  final BlobStore blobs;

  /// Small persistent state. Never put credentials here: use [secrets].
  final KeyValueStore kv;

  /// Credentials (Suwayomi basic auth, AniList / MAL tokens). Android: the
  /// Keystore via flutter_secure_storage. Web: the desktop wrapper's
  /// `/secrets/` routes, backed by a 0600 file in `~/.config/kartka/`
  /// (never IndexedDB, which any script on the origin can dump).
  final KeyValueStore secrets;

  /// CBZ / folder import.
  final FilePicker filePicker;

  /// OAuth sign-in round trip.
  final OAuthRedirect oauth;

  /// Files a PC pulls to debug the app (the rolling diagnostics log,
  /// `DiagnosticsLog.of(diagnostics)`). Android: the app-specific external
  /// files dir, `/sdcard/Android/data/com.kuhy.kartka/files/`, which
  /// `adb pull` reaches on a release build without root. Web: the wrapper's
  /// `/files/` root, i.e. `~/.local/share/kartka-desktop/files/`.
  final BlobStore diagnostics;

  /// Headless engine and "Open in WebView"
  /// (docs/DOCS-contracts-webview.md); optional, so constructions that
  /// predate it keep compiling.
  final KartkaBrowser browser;

  /// Disposable blobs worth keeping across launches, e.g. cover images
  /// (`CoverCache`). Android: the app cache dir, which the OS may clear.
  /// Web: the wrapper's `/files/` root, under `cache/`. Null: memory only.
  final BlobStore? cache;

  /// Shared storage that outlives an uninstall (Android, all-files access
  /// granted), or null. Holds the local-files library copy.
  final BlobStore? keep;

  /// The in-app Tachiyomi extension runtime (contracts-runtime §18).
  /// Android only; null on web, where the desktop keeps Suwayomi.
  final ExtensionRuntime? extensions;

  /// Time off the screen; Android only.
  final BackgroundJob? job;
}
