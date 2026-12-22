import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/platform/http_client.dart';
import 'package:kartka/platform/oauth_redirect.dart';
import 'package:kartka/site/site_stubs.dart';

void main() {
  test('the public build has no network and no sign-in', () async {
    final url = Uri.parse('https://example.com/');
    await expectLater(
      NoNetworkHttp().send('GET', url),
      throwsA(isA<KartkaNetworkException>()),
    );
    expect(const NoOAuth().redirectUri, Uri());
    await expectLater(
      const NoOAuth().authorize(url),
      throwsA(isA<OAuthCancelled>()),
    );
  });
}
