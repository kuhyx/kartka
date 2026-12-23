import 'dart:async';
import 'dart:convert';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/redact.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/open_check/manga_opener.dart';
import 'package:kartka/platform/blob_store.dart';

/// Opens every manga of the library and writes which ones fail, and why
/// (kuhy, bcf6a474: "test all of them"; a block hit 522 of 713 manga and
/// tapping a few showed only some of what was left).
///
/// `tools/phone/check_all_manga.sh` asks for a run by putting [requestKey]
/// into the store a PC can reach, starts the app, and reads [reportKey]:
///
/// - the request: `{"id": "<any>", "newest": false, "offScreen": true,
///   "keys": [..]}`; `keys` absent = the whole library, `newest` = each
///   manga's last chapter instead of its Continue one;
/// - the report, one JSON line each: `{"id", "total"}`, then one line per
///   manga opened, then `{"done": true}`. A failed manga goes once more at
///   the end (`"try": 2`), as a dropped connection is no broken manga; the
///   later line counts.
///
/// A run the app did not finish goes on at the next start, and one waits
/// while the app is off screen: Android cuts its network there, and every
/// manga would fail for that. `offScreen` = the PC keeps the network open, so
/// the run goes on behind whatever kuhy does with the phone.
class OpenCheck implements LibraryStartTask {
  /// A check over [files], the store shared with the PC.
  new({
    required this.files,
    required this.library,
    required this.open,
    required this.onScreen,
    this.parallel = 3,
    this.pace = const Duration(seconds: 2),
    this.limit = const Duration(minutes: 1),
    this._sleep = Future<void>.delayed,
  });

  /// Blob key of the request.
  static const requestKey = 'open-check/request.json';

  /// Blob key of the report.
  static const reportKey = 'open-check/report.jsonl';

  /// Where the request and the report are.
  final BlobStore files;

  /// Every library entry.
  final Future<List<LibraryEntry>> Function() library;

  /// Opens one manga ([MangaOpener.open]).
  final Future<Opened> Function(LibraryEntry entry, {bool newest}) open;

  /// Completes when the app is on screen: with true if it had to wait.
  final Future<bool> Function() onScreen;

  /// Manga opened at once.
  final int parallel;

  /// The gap between two starts: MangaDex gives 40 page lists a minute, and
  /// kuhy may read meanwhile.
  final Duration pace;

  /// Longest wait for one manga.
  final Duration limit;

  final Future<void> Function(Duration) _sleep;
  final _lines = <Map<String, Object?>>[];
  Future<void> _written = Future.value();
  bool _offScreen = false;

  /// Waits for the screen when the run needs it: true if it had to wait.
  Future<bool> _ready() => _offScreen ? Future.syncValue(false) : onScreen();

  @override
  Future<void> start() async {
    final asked = _decoded(await files.get(requestKey)).firstOrNull;
    if (asked == null) return;
    final before = _decoded(await files.get(reportKey));
    _lines.clear();
    if (before.firstOrNull?['id'] == asked['id']) {
      if (before.last['done'] == true) return;
      _lines.addAll(before);
    }
    final only = (asked['keys'] as List<Object?>?)?.toSet();
    final newest = asked['newest'] == true;
    _offScreen = asked['offScreen'] == true;
    final all = [
      for (final e in await library())
        if (only == null || only.contains(e.key)) e,
    ];
    if (_lines.isEmpty) _lines.add({'id': asked['id'], 'total': all.length});
    for (final attempt in [1, 2]) {
      await _pass(_left(all, attempt), attempt, newest: newest);
    }
    _add({'done': true});
    await _written;
    await files.delete(requestKey);
  }

  /// The entries of [all] that attempt [attempt] still has to open: the ones
  /// without a line, then the ones that failed once.
  List<LibraryEntry> _left(List<LibraryEntry> all, int attempt) {
    final last = {for (final l in _lines) l['key']: l};
    return [
      for (final e in all)
        if (switch (last[e.key]) {
          null => true,
          final l => attempt == 2 && l['stage'] != null && l['try'] == 1,
        })
          e,
    ];
  }

  Future<void> _pass(
    List<LibraryEntry> entries,
    int attempt, {
    required bool newest,
  }) async {
    final running = <Future<void>>{};
    for (final entry in entries) {
      while (running.length >= parallel) {
        await Future.any(running);
      }
      await _ready();
      final one = _one(entry, attempt, newest: newest);
      running.add(one);
      unawaited(one.whenComplete(() => running.remove(one)));
      await _sleep(pace);
    }
    await running.toList().wait;
  }

  Future<void> _one(
    LibraryEntry entry,
    int attempt, {
    required bool newest,
  }) async {
    final watch = Stopwatch()..start();
    final line = <String, Object?>{
      'key': entry.key,
      'title': entry.title,
      'try': attempt,
    };
    try {
      final got = await open(entry, newest: newest).timeout(limit);
      line.addAll({
        'chapter': got.chapterUrl,
        'pages': got.pages,
        if (got.standIn) 'standIn': true,
        if (got.offline) 'offline': true,
        'host': got.host,
        'note': ?got.note,
      });
    } on Object catch (e) {
      if (await _ready()) return await _one(entry, attempt, newest: newest);
      final failure = e is OpenFailure ? e : null;
      line.addAll({
        'chapter': failure?.chapterUrl,
        'stage': failure?.stage.name ?? 'open',
        'error': redactUrlQueries('$e'),
        if (failure?.elsewhere case final why?)
          'elsewhere': redactUrlQueries(why),
      });
    }
    _add(line..['ms'] = watch.elapsedMilliseconds);
  }

  void _add(Map<String, Object?> line) {
    _lines.add(line);
    final text = _lines.map((l) => '${jsonEncode(l)}\n').join();
    // A failed write is made good by the next line's.
    _written = _written
        .then((_) => files.put(reportKey, utf8.encode(text)))
        .onError((_, _) {});
  }

  /// The JSON objects in [bytes], one a line; anything else is left out.
  static List<Map<String, Object?>> _decoded(List<int>? bytes) {
    final found = <Map<String, Object?>>[];
    for (final l in const LineSplitter().convert(utf8.decode(bytes ?? []))) {
      try {
        if (jsonDecode(l) case final Map<String, Object?> json) found.add(json);
      } on FormatException {
        // A line cut short by a kill.
      }
    }
    return found;
  }
}
