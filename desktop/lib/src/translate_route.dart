import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

/// Largest page picture taken; the translator's own cap.
const int _maxPicture = 32 << 20;

/// Starts the translator; true when that worked.
typedef StartTranslator = Future<bool> Function();

Future<bool> _startUnit() async {
  const words = ['--user', 'start', 'mangatl.service'];
  return (await Process.run('systemctl', words)).exitCode == 0;
}

/// `POST /translate`: a Japanese page in, the page lettered in English out.
///
/// The work is mangatl's (~/src/mangatl), a server on this PC. It holds about
/// 10 GB of the graphics card, so it only starts for a page and ends by
/// itself when unused. Its answer goes on as it is: 422 is a page without
/// text, 503 a translator that does not start.
class TranslateRoute {
  /// [base], [start] and [startLimit] are for tests.
  new({
    Uri? base,
    this.start = _startUnit,
    this.startLimit = const Duration(minutes: 1),
  }) : base = base ?? Uri.parse('http://127.0.0.1:8781');

  /// Where mangatl listens.
  final Uri base;

  /// Starts it.
  final StartTranslator start;

  /// How long a start may take.
  final Duration startLimit;

  final HttpClient _client = HttpClient();

  /// Handles [request].
  Future<void> handle(HttpRequest request) async {
    final res = request.response;
    if (request.method != 'POST') {
      res.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final picture = BytesBuilder(copy: false);
    await for (final part in request) {
      picture.add(part);
      if (picture.length > _maxPicture) {
        res.statusCode = HttpStatus.requestEntityTooLarge;
        return;
      }
    }
    if (!await _ready()) {
      res.statusCode = HttpStatus.serviceUnavailable;
      return;
    }
    try {
      final post = await _client.postUrl(base.resolve('/api/letter'));
      post.headers.contentType = ContentType.binary;
      post.add(picture.takeBytes());
      final answer = await post.close();
      res
        ..statusCode = answer.statusCode
        ..headers.contentType = answer.headers.contentType;
      await res.addStream(answer);
    } on IOException {
      res.statusCode = HttpStatus.badGateway;
    }
  }

  /// Drops the connections; the translator ends by itself.
  void close() => _client.close(force: true);

  Future<bool> _healthy() async {
    try {
      final request = await _client.getUrl(base.resolve('/api/health'));
      final answer = await request.close();
      await answer.drain<void>();
      return answer.statusCode == HttpStatus.ok;
    } on IOException {
      return false;
    }
  }

  Future<bool> _ready() async {
    if (await _healthy()) return true;
    if (!await start()) return false;
    final watch = Stopwatch()..start();
    while (watch.elapsed < startLimit) {
      if (await _healthy()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }
}
