// coverage:ignore-file
// Thin wiring: one call to the wrapper's own route.
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kartka/platform/sync_access.dart';
import 'package:kartka/platform/translate_refusal.dart';
import 'package:kartka/platform/wrapper_protocol.dart';

final _client = WrapperApiClient(http.Client(), Uri.base);

/// Hands [page] to the wrapper and answers it in English.
Future<Uint8List> translatePage(Uint8List page) async {
  try {
    final answer = await _client.post(
      Uri.base.resolve(KartkaWrapper.translatePath),
      body: page,
    );
    return englishPage(answer.statusCode, answer.bodyBytes);
  } on http.ClientException {
    throw TranslateRefusal.offline;
  }
}
