import 'dart:async';

import 'package:flutter/foundation.dart';

/// The pages shown in English in place of their own picture, for as long as
/// the reader is open. A page is its chapter's URL and its index.
class EnglishPages extends ChangeNotifier {
  final Map<(String, int), Future<Uint8List>> _shown = {};
  final Set<(String, int)> _running = {};
  bool _disposed = false;

  /// Whether a page is being translated now.
  bool get busy => _running.isNotEmpty;

  /// The English picture of page [index], null while it shows its own. Its
  /// future is complete already, so a view draws it at once.
  Future<Uint8List>? of(String chapter, int index) => _shown[(chapter, index)];

  /// Shows what [translate] answers as page [index]. A page already under way
  /// is not asked for twice; the error of [translate] goes on.
  Future<void> show(
    String chapter,
    int index,
    Future<Uint8List> Function() translate,
  ) async {
    final page = (chapter, index);
    if (!_running.add(page)) return;
    notifyListeners();
    try {
      _shown[page] = SynchronousFuture(await translate());
    } finally {
      _running.remove(page);
      if (!_disposed) notifyListeners();
    }
  }

  /// Shows page [index] as it was drawn.
  void hide(String chapter, int index) {
    if (_shown.remove((chapter, index)) != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
