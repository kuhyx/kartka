import 'dart:typed_data';

/// Why a page stays as it is, though nothing is broken.
enum TranslateRefusal implements Exception {
  /// No text was found on the page.
  wordless('Wordless'),

  /// The PC, or the translator on it, does not answer.
  offline('Offline'),

  /// This phone has no sign-in or no passphrase to reach the PC with.
  locked('Locked'),

  /// The picture does not fit into one request to the PC.
  oversized('Oversized');

  new(this.word);

  /// What the screen says.
  final String word;
}

/// The page in mangatl's answer, or what its [status] means.
Uint8List englishPage(int status, Uint8List body) => switch (status) {
  200 => body,
  422 => throw TranslateRefusal.wordless,
  502 || 503 || 504 => throw TranslateRefusal.offline,
  _ => throw StateError('The translator answered $status'),
};
