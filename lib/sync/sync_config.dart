/// Kartka's Firebase sync project (the shared `kuhy-syncs` RTDB).
library;

import 'package:crdt_sync_flutter/crdt_sync_flutter.dart' show SyncApp;
import 'package:kartka/platform/sync_access.dart';
import 'package:kartka/sync/sync_project.dart';

/// The app every kuhy device syncs as: [kKartkaProject], whose database rules
/// (pinned to [SyncApp.expectedUid]), not secrecy, protect the data.
const SyncApp kKartkaSync = SyncApp(
  project: kKartkaProject,
  expectedUid: 'OvA2REQyLIhAHOEjzwS1o877rgG3',
);

/// [kKartkaSync] as this build reaches it: on the web build it also adopts a
/// session the wrapper seeds (agent instance only, §17). Every account load
/// and `openSync` goes through this, so no path skips the seed.
final SyncAccess kartkaSyncAccess = SyncAccess.of(kKartkaSync);
