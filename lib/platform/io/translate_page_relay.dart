// coverage:ignore-file
// Thin wiring: the relay client of kuhyx/utils carries the page to the PC.
import 'dart:convert';
import 'dart:typed_data';

import 'package:kartka/platform/translate_refusal.dart';
import 'package:kartka/sync/sync_config.dart';
import 'package:relay_http_flutter/relay_http_flutter.dart';

/// Sealing and base64 nearly double a picture; one database value holds 10 MB.
const int _maxPicture = 5 << 20;

RelayDoor? _door;

/// The same nodes as `--root` of kartka-phone-bridge (`scripts/deploy.sh`).
Future<RelayDoor> _open() => RelayDoor.open(
  RelayFirebaseConfig(
    apiKey: kKartkaSync.project.apiKey,
    databaseUrl: kKartkaSync.project.databaseUrl,
    syncUid: kKartkaSync.expectedUid,
    // Only for a sign-in here; the sync account's own is used instead.
    serverClientId: '',
  ),
  base: 'kartkapc/v1',
);

/// Sends [page] to the PC and answers it in English.
Future<Uint8List> translatePage(Uint8List page) async {
  if (page.length > _maxPicture) throw TranslateRefusal.oversized;
  final door = _door ??= await _open();
  if (!await door.auth.hasSession() || !await door.gate.unlock()) {
    throw TranslateRefusal.locked;
  }
  try {
    final answer = await door.client.post(
      Uri.parse('http://pc/api/letter'),
      body: jsonEncode({'image': base64Encode(page)}),
    );
    return englishPage(answer.statusCode, answer.bodyBytes);
  } on PcException {
    throw TranslateRefusal.offline;
  }
}
