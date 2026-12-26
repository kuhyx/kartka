import 'dart:convert';

import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/downloads/engine/download_engine.dart';
import 'package:kartka/downloads/keys.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/key_value_store.dart';

/// Queues chapters that appeared since the last check, for library manga,
/// when the "auto-download new chapters" setting is on.
///
/// Runs only while the app is open, via [checkIfDue] (called when the
/// download service first loads and when the Downloads screen opens); there
/// is no timer and no background worker in v1. The first time a manga is
/// seen its current chapters become the baseline, so enabling the setting
/// never downloads a whole back catalogue.
class AutoDownloader {
  /// Creates the checker.
  new({
    required this.kv,
    required this.library,
    required this.findSource,
    required this.enqueue,
    Stream<String>? remoteChanges,
    DateTime Function()? now,
    this.quiet,
  }) : _now = now ?? DateTime.now {
    // Turned on from another device: the same fresh start as [setEnabled].
    remoteChanges?.where((k) => k == autoDownloadKvKey).listen((_) async {
      if (await enabled()) await _forgetBaselines();
    });
  }

  /// Setting and known-chapter storage.
  final KeyValueStore kv;

  /// Library entries (the library accessor's `library.watch()`).
  final Stream<List<LibraryEntry>> Function() library;

  /// Resolves an entry's source.
  final SourceLookup findSource;

  /// Queues one chapter (the download service's `enqueue`).
  final Future<void> Function(MangaKey key, ChapterInfo chapter) enqueue;

  /// Holds each manga's check while the user taps around (d4a6f1c5).
  final UserQuiet? Function()? quiet;

  final DateTime Function() _now;

  /// Whether new chapters are downloaded automatically.
  Future<bool> enabled() async => await kv.get(autoDownloadKvKey) == 'true';

  /// Turns the setting on or off. Turning it on forgets the old baselines,
  /// so chapters released while it was off are not downloaded as a backlog.
  Future<void> setEnabled({required bool enabled}) async {
    if (enabled) await _forgetBaselines();
    await kv.set(autoDownloadKvKey, '$enabled');
  }

  Future<void> _forgetBaselines() async {
    final known = await kv.entries(prefix: knownChaptersKvPrefix);
    for (final key in known.keys) {
      await kv.remove(key);
    }
  }

  /// Checks every library manga once; returns how many chapters were queued.
  Future<int> check() async {
    if (!await enabled()) return 0;
    var queued = 0;
    for (final entry in await library().first) {
      if (entry.removed) continue;
      final source = await findSource(entry.sourceId);
      if (source == null) continue;
      final List<ChapterInfo> chapters;
      try {
        await quiet?.call()?.turn(entry.sourceId);
        // Behind the covers and pages on screen (bcf6a474).
        chapters = await runAsAhead(
          () => source.chapters(entry.mangaUrl),
          cancellable: false,
        );
      } on Object {
        continue; // a source that is down is retried at the next check
      }
      queued += await _diff(entry.key, chapters);
    }
    return queued;
  }

  Future<int> _diff(MangaKey key, List<ChapterInfo> chapters) async {
    final kvKey = '$knownChaptersKvPrefix${mangaKeyHash(key)}';
    final raw = await kv.get(kvKey);
    final known = raw == null
        ? null
        : (jsonDecode(raw) as List<Object?>).cast<String>().toSet();
    final fresh = [
      if (known != null)
        for (final c in chapters)
          if (!known.contains(c.url)) c,
    ];
    for (final c in fresh) {
      await enqueue(key, c);
    }
    final all = {...?known, for (final c in chapters) c.url};
    await kv.set(kvKey, jsonEncode(all.toList()));
    return fresh.length;
  }

  /// Runs [check] unless one ran less than [every] ago; returns whether
  /// it ran.
  Future<bool> checkIfDue({Duration every = const Duration(hours: 6)}) async {
    final last = await kv.get(autoLastCheckKvKey);
    final now = _now();
    if (last != null && now.difference(DateTime.parse(last)) < every) {
      return false;
    }
    await kv.set(autoLastCheckKvKey, now.toUtc().toIso8601String());
    await check();
    return true;
  }
}
