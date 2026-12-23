import 'dart:async';
import 'dart:convert';

import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/sources/suwayomi/search_slots.dart';
import 'package:kartka/sources/suwayomi/suwayomi_exceptions.dart';
import 'package:kartka/sources/suwayomi/suwayomi_queries.dart';
import 'package:kartka/sources/suwayomi/suwayomi_settings.dart';

/// Returns the settings to use for the next request.
typedef SettingsReader = SuwayomiSettings Function();

/// Minimal GraphQL-over-HTTP client for Suwayomi-Server.
///
/// Posts `{operationName, query, variables}` through [KartkaHttp] with the
/// basic-auth header and unwraps `data`, turning HTTP and GraphQL failures
/// into [SuwayomiException]s.
class SuwayomiClient {
  /// Creates a client reading fresh [settings] on every call.
  new({
    required this.http,
    required this.settings,
    this.retryDelay = const Duration(seconds: 1),
    this.quietHold = const Duration(seconds: 2),
    this.heavyCalls = 3,
  });

  /// The app's only HTTP client.
  final KartkaHttp http;

  /// Current connection settings.
  final SettingsReader settings;

  /// Wait before the one retry of a [_retryable] failure.
  final Duration retryDelay;

  /// Longest a [runAsQuiet] call waits for the other calls to finish.
  final Duration quietHold;

  /// Calls that may be in flight at once, [_light] ones apart.
  ///
  /// On the web the app's calls and the grid's covers share the browser's
  /// six connections to the wrapper. A tapped manga's refreshes (a site
  /// request each, 1-3 s) beside a browse page and a library check held
  /// them all, and its stored chapters waited for a free one: 0.7-2 s
  /// for a 7 ms read (details.refresh).
  final int heavyCalls;

  /// Operations of one database read: they never wait for a free slot.
  static const _light = {
    'KartkaStoredChapters',
    'KartkaMangaId',
    'KartkaChapterId',
  };

  late final _heavySlots = SearchSlots(heavyCalls);

  /// Calls in flight that are not quiet.
  var _busy = 0;
  Completer<void>? _idle;
  final _quietSlot = SearchSlots(1);

  static final _operationName = RegExp(r'^\w+ (\w+)');

  /// A dropped connection, `Read failed` included (dart:io's socket read
  /// failing mid-response, 9f5d99f4): it usually passes on a second try.
  /// (A slow upstream is not retried here: callers such as the download
  /// engine already retry it, and each try can take 20 s.)
  static final _retryable = RegExp(
    'connection abort|Connection reset|Connection closed|Read failed|'
    'Write failed',
    caseSensitive: false,
  );

  /// Operations that change the server: never sent twice. Every other
  /// one, `mutation` or not, only fetches (`fetchChapterPages`, ...).
  static const _changesServer = {'KartkaUpdateExtension'};

  /// Runs [document] with [variables] and returns its `data` object. A
  /// [_retryable] failure is retried once after [retryDelay] (not for an
  /// operation that changes the server).
  ///
  /// A [runAsQuiet] call goes alone and waits for the others first.
  Future<Map<String, Object?>> run(
    String document, [
    Map<String, Object?> variables = const {},
  ]) async {
    if (isQuietCall) {
      return await _quietSlot.run(() async {
        if (_busy > 0) {
          await (_idle ??= Completer<void>()).future.timeout(
            quietHold,
            onTimeout: () {},
          );
        }
        return await _heavySlots.run(() => _retrying(document, variables));
      });
    }
    _busy++;
    try {
      final op = _operationName.firstMatch(document)?.group(1);
      final lift = currentLift;
      if (_light.contains(op) || isShownCall || (lift?.isLifted ?? false)) {
        return await _retrying(document, variables);
      }
      // A lifted call (a warmed page list the tapped chapter joined)
      // leaves the queue and goes at once, like a shown one (4737fcec).
      return await _heavySlots.run(
        () => _retrying(document, variables),
        skip: lift?.lifted,
      );
    } finally {
      if (--_busy == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  Future<Map<String, Object?>> _retrying(
    String document,
    Map<String, Object?> variables,
  ) async {
    try {
      return await _run(document, variables);
    } on Object catch (e) {
      final op = _operationName.firstMatch(document)?.group(1);
      if (_changesServer.contains(op) || !_retryable.hasMatch('$e')) rethrow;
      await Future<void>.delayed(retryDelay);
      return await _run(document, variables);
    }
  }

  Future<Map<String, Object?>> _run(
    String document,
    Map<String, Object?> variables,
  ) async {
    final current = settings();
    if (!current.isConfigured) throw const SuwayomiNotConfiguredException();
    final response = await http.post(
      current.graphqlUri,
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        ...current.authHeaders,
      },
      body: jsonEncode({
        'operationName': _operationName.firstMatch(document)!.group(1),
        'query': document,
        'variables': variables,
      }),
    );
    if (response.statusCode == 401) throw const SuwayomiAuthException();
    if (!response.ok) {
      throw SuwayomiException('HTTP ${response.statusCode}');
    }
    return _data(response.body);
  }

  /// Checks URL and credentials; returns e.g. `Suwayomi-Server v2.4.2366`.
  Future<String> testConnection() async {
    final data = await run(SuwayomiQueries.about);
    final about = data['aboutServer']! as Map<String, Object?>;
    return '${about['name']} ${about['version']}';
  }

  static Map<String, Object?> _data(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const SuwayomiException('not a GraphQL response');
    }
    if (decoded is! Map<String, Object?>) {
      throw const SuwayomiException('not a GraphQL response');
    }
    final errors = decoded['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final message = first is Map ? '${first['message']}' : '$first';
      final line = message.split(RegExp(r'[\r\n]')).first;
      if (line.endsWith(': Refresh manga')) {
        throw SuwayomiStaleChapterException(line);
      }
      throw SuwayomiException(line);
    }
    final data = decoded['data'];
    if (data is! Map<String, Object?>) {
      throw const SuwayomiException('response has no data');
    }
    return data;
  }
}
