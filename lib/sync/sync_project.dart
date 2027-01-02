/// Where kartka's sync data lives. Apart from `sync_config.dart`, which needs
/// Flutter, so a command-line tool can use it.
library;

import 'package:crdt_sync/crdt_sync.dart' show FirebaseProject;

/// The shared project every kuhy app syncs through. Safe to commit: the Web
/// API key is a public identifier that already ships inside every APK. The
/// account password is never in source; it is entered once on the sync
/// account screen and kept in the OS keystore.
const FirebaseProject kKartkaProject = FirebaseProject(
  apiKey: 'AIzaSyCF_sA3xCMehAYXK8eND-rAygb9NXXW_8E', // gitleaks:allow - public Firebase client key
  // Must be the regional host: `*.firebaseio.com` answers 404.
  databaseUrl:
      'https://kuhy-syncs-default-rtdb.europe-west1.firebasedatabase.app',
);
