// Changes kuhy's library with no app and no phone involved: it writes to the
// account's sync database, and each device takes the change over by itself.
//
//   fvm dart run tools/library/kartka_library.dart list [--removed] [<text>]
//   fvm dart run tools/library/kartka_library.dart remove  [--dry-run] <key|title>...
//   fvm dart run tools/library/kartka_library.dart restore [--dry-run] <key|title>...
//
// A title may be a part of it, as long as it names one entry; when one of
// them does not, nothing is changed. `restore` undoes `remove`.
// Signs in with ~/.config/kartka-agent/firebase_auth.json (KARTKA_AUTH).
//
// Exit 0: done. 1: refused or failed, nothing changed. 2: bad usage.
import 'dart:convert';
import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:http/http.dart' as http;
import 'package:kartka/core/models/models.dart';
import 'package:kartka/platform/http_kartka.dart';
import 'package:kartka/sync/firebase_transport.dart';
import 'package:kartka/sync/headless/remote_library.dart';
import 'package:kartka/sync/sync_project.dart';

Future<void> main(List<String> args) async {
  final flags = args.where((a) => a.startsWith('--')).toSet();
  final words = args.where((a) => !a.startsWith('--')).toList();
  final verb = words.isEmpty ? '' : words.removeAt(0);
  final known = verb == 'list' ? {'--removed'} : {'--dry-run'};
  if (!{'list', 'remove', 'restore'}.contains(verb) ||
      flags.difference(known).isNotEmpty ||
      (verb == 'list' ? words.length > 1 : words.isEmpty)) {
    stderr.writeln(
      'usage: kartka_library.dart list [--removed] [<text>]\n'
      '       kartka_library.dart remove|restore [--dry-run] <key|title>...',
    );
    exit(2);
  }
  final client = http.Client();
  try {
    final library = _open(client);
    if (verb == 'list') {
      final text = words.isEmpty ? '' : words.single.toLowerCase();
      final all = await library.entries(removed: flags.contains('--removed'));
      all.where((e) => e.title.toLowerCase().contains(text)).forEach(_print);
    } else {
      final removed = verb == 'remove';
      final found = await library.find(words, removed: !removed);
      found.forEach(_print);
      if (flags.contains('--dry-run')) {
        stdout.writeln('dry run: nothing changed');
      } else {
        await library.setRemoved(found, removed: removed);
        stdout.writeln('${verb}d ${found.length}');
      }
    }
  } on Exception catch (e) {
    stderr.writeln('kartka_library: $e');
    exitCode = 1;
  } finally {
    client.close();
  }
}

void _print(LibraryEntry e) => stdout.writeln('${e.title}\t${e.key}');

RemoteLibrary _open(http.Client client) {
  final env = Platform.environment;
  final auth = File(
    env['KARTKA_AUTH'] ??
        '${env['HOME']}/.config/kartka-agent/firebase_auth.json',
  );
  final rest = FirebaseRestClient(
    databaseUrl: kKartkaProject.databaseUrl,
    httpClient: client,
    auth: FirebaseTokenProvider(
      apiKey: kKartkaProject.apiKey,
      // Read only: the agent and other tools sign in with the same file.
      store: InMemoryCredentialStore(
        FirebaseCredentials.fromJson(
          jsonDecode(auth.readAsStringSync()) as Map<String, dynamic>,
        ),
      ),
      httpClient: client,
    ),
  );
  final host = Platform.localHostname.replaceAll(RegExp('[^A-Za-z0-9]'), '_');
  return RemoteLibrary(
    FirebaseTransport(
      writer: FirebaseRestWriter(rest),
      http: DirectKartkaHttp(client),
      databaseUrl: kKartkaProject.databaseUrl,
    ),
    deviceId: 'cli-$host',
  );
}
