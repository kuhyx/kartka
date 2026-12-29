// coverage:ignore-file
// Entry point: builds the real platform and registry, then hands over to
// KartkaApp (covered by test/app/shell_test.dart).
import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show LoginMirrorResult, installAppErrors;
import 'package:flutter/widgets.dart';
import 'package:kartka/app/app.dart';
import 'package:kartka/app/app_errors.dart';
import 'package:kartka/app/redacted_logging.dart';
import 'package:kartka/app/registry.dart';
import 'package:kartka/app/until_foreground.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/startup_marks.dart';
import 'package:kartka/platform/create_platform.dart';
import 'package:kartka/platform/sync_access.dart';

Future<void> main(List<String> args) async {
  // The launch's clock starts here (LibraryProbe, library.load a133bbb8).
  final marks = StartupMarks.launch..mark('main');
  WidgetsFlutterBinding.ensureInitialized();
  installRedactedLogging();
  final platform = await createPlatform();
  marks.mark('platform');
  // Restore / mirror the sync login (the shared kuhy-sync login file) before the
  // first screen, so a reinstall is signed in. Unavailable = no all-files
  // grant yet: createPlatform's keep store already opened the settings page
  // for it, so retry when the app resumes from there.
  final mirror = await SyncAccess.syncLoginMirror();
  if (mirror == LoginMirrorResult.unavailable) {
    WidgetsBinding.instance.addObserver(LoginMirrorRetry());
  }
  marks.mark('login_mirror');
  final log = DiagnosticsLog.of(platform.diagnostics)..stampBuild();
  // Every error and every wait over 1 s goes to the PC's app-errors ingest,
  // which files a board ticket (kuhyx/utils DOCS-app-errors.md); kartka's
  // own reports pass the environment filter on the way (app_errors.dart).
  final errors = await installAppErrors(kartkaErrorsConfig());
  bridgeDiagnostics(log, errors);
  marks.mark('errors');
  final registry = KartkaRegistry.build(platform, kartkaFeatureFactories);
  marks.mark('registry');
  // Started for the source check alone (AppEngine.kt): the registry serves
  // the job, and the screens wait until the user opens the app.
  if (args.contains('--job')) await untilFirstScreen();
  runApp(KartkaApp(registry: registry, platform: platform));
  WidgetsBinding.instance.addPostFrameCallback((_) => marks.mark('frame'));
}
