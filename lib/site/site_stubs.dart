/// What the public build has instead of a backend: a network that refuses
/// every request and a sign-in that never happens.
library;

import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/oauth_redirect.dart';

/// Refuses every request: the public build reads only the visitor's files.
class NoNetworkHttp extends KartkaHttp {
  /// Creates the refusing client.
  new();

  @override
  Future<KartkaResponse> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async => throw KartkaNetworkException('no network in this build', url);
}

/// Nothing to sign in to.
class NoOAuth implements OAuthRedirect {
  /// Creates the stub.
  const new();

  @override
  Uri get redirectUri => Uri();

  @override
  Future<Uri> authorize(
    Uri authorizationUrl, {
    Duration timeout = const Duration(minutes: 5),
  }) async => throw const OAuthCancelled();
}
