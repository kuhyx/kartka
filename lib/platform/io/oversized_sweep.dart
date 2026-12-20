import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:kartka/platform/size_cap.dart';

/// What one [shrinkOversizedFiles] run found and did.
class SweepReport {
  /// A report of [found] files over the cap, [shrunk] of them made to fit.
  const new({required this.found, required this.shrunk, required this.left});

  /// Files over the cap when the sweep started.
  final int found;

  /// Of those, the ones rewritten under the cap.
  final int shrunk;

  /// Paths still over the cap (not images, or no encoding fitted).
  final List<String> left;

  /// The report as JSON (the file a PC pulls to check a sweep).
  String toJson() =>
      jsonEncode({'found': found, 'shrunk': shrunk, 'left': left});
}

/// Every file under [roots] over [maxBytes], listed off the UI isolate.
Future<List<String>> findOversizedFiles(
  List<String> roots, {
  int maxBytes = maxStoredFileBytes,
}) => Isolate.run(() {
  final found = <String>[];
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final e in dir.listSync(recursive: true, followLinks: false)) {
      if (e is File && !e.path.endsWith('.tmp') && e.lengthSync() > maxBytes) {
        found.add(e.path);
      }
    }
  }
  return found..sort();
});

/// Shrinks every file under [roots] over [maxBytes] with [shrink], one at
/// a time, each rewritten tmp-then-rename (a crash keeps the old file).
Future<SweepReport> shrinkOversizedFiles(
  List<String> roots,
  ImageShrinker shrink, {
  int maxBytes = maxStoredFileBytes,
  OversizeKept? onKept,
}) async {
  final found = await findOversizedFiles(roots, maxBytes: maxBytes);
  final left = <String>[];
  for (final path in found) {
    final file = File(path);
    final bytes = await file.readAsBytes();
    final capped = await capBytes(
      bytes,
      shrink,
      maxBytes: maxBytes,
      onKept: (reason) => onKept?.call(path, bytes, reason),
    );
    if (identical(capped, bytes)) {
      left.add(path);
      continue;
    }
    final tmp = File('$path.tmp');
    await tmp.writeAsBytes(capped, flush: true);
    await tmp.rename(path);
  }
  return SweepReport(
    found: found.length,
    shrunk: found.length - left.length,
    left: left,
  );
}

/// Runs [shrinkOversizedFiles] once per install: [done] marks a finished
/// sweep (an interrupted one runs again next launch), [report] receives the
/// result as JSON and [onKept] hears of each file left over the cap.
Future<void> sweepOversizedOnce({
  required List<String> roots,
  required ImageShrinker shrink,
  required File done,
  required File report,
  OversizeKept? onKept,
}) async {
  if (done.existsSync()) return;
  final result = await shrinkOversizedFiles(roots, shrink, onKept: onKept);
  await report.parent.create(recursive: true);
  await report.writeAsString(result.toJson());
  await done.writeAsString(DateTime.now().toUtc().toIso8601String());
}
