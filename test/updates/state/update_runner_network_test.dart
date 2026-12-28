import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/core/diagnostics/diagnostics.dart';
import 'package:kartka/core/diagnostics/upload_rule.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/net/network_errors.dart';
import 'package:kartka/core/source/unknown_source_error.dart';
import 'package:kartka/core/updates/chapter_update_checker.dart';
import 'package:kartka/library/ports.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_stores.dart';
import 'package:kartka/updates/state/update_runner.dart';

const _lookup =
    'ClientException with SocketException: Failed host lookup: '
    "'suwayomi.kuhy.duckdns.org' (OS Error: No address associated with "
    'hostname, errno = 7), uri=https://suwayomi.kuhy.duckdns.org/api/graphql';

const _upstreamTimeout =
    'SuwayomiException: Exception while fetching data (/fetchSourceManga) '
    ': timeout';

UpdateResult _found(MangaKey key) =>
    UpdateFound(key, chapters: const [], added: const [], firstCheck: false);

void main() {
  test('transient and offline errors are told apart from source errors', () {
    expect(isTransientNetworkError(TimeoutException('slow')), isTrue);
    expect(isTransientNetworkError(Exception(_lookup)), isTrue);
    for (final text in [
      'ClientException: Software caused connection abort, uri=x',
      'ClientException: Connection reset by peer',
      'ClientException: Connection closed before full header was received',
      _upstreamTimeout,
    ]) {
      expect(isTransientNetworkError(Exception(text)), isTrue, reason: text);
      expect(isOfflineError(Exception(text)), isFalse, reason: text);
    }
    expect(isOfflineError(Exception(_lookup)), isTrue);
    expect(isOfflineError(Exception('Network is unreachable')), isTrue);
    expect(isTransientNetworkError(StateError('Unknown source x')), isFalse);
    expect(isOfflineError(StateError('Unknown source x')), isFalse);
  });

  test("the Android extension runtime's Java DNS failure is offline "
      '(aac6514f)', () {
    const java = ExtensionRuntimeException(
      'Unable to resolve host "cdn.atsu.moe": No address associated with '
      'hostname',
    );
    expect(isTransientNetworkError(java), isTrue);
    expect(isOfflineError(java), isTrue);
    expect(isEnvironmentError(java), isTrue);
  });

  test("Java's socket timeout from the extension runtime is transient "
      '(07626036)', () {
    const java = ExtensionRuntimeException('timeout');
    expect(isTransientNetworkError(java), isTrue);
    expect(isOfflineError(java), isFalse);
    expect(isEnvironmentError(java), isTrue);
    expect(isEnvironmentError(StateError('timeout of x')), isFalse);
  });

  // OkHttp's text for a refused, reset or unroutable connect.
  test("Java's failed connect is retried, and never a ticket "
      '(db8ca431)', () async {
    const java = ExtensionRuntimeException(
      'Failed to connect to explosm.net/63.176.8.218:443',
    );
    expect(isTransientNetworkError(java), isTrue);
    expect(isOfflineError(java), isFalse);
    const other = ExtensionRuntimeException('Failed to connect to the reader');
    expect(isTransientNetworkError(other), isFalse);
    expect(isEnvironmentError(other), isFalse);

    for (final (failures, failed) in [(1, 0), (99, 1)]) {
      final log = DiagnosticsLog(MemoryBlobStore());
      var calls = 0;
      final runner = UpdateRunner(
        libraryKeys: () async => [mangaKeyOf('ext:1', '/a')],
        check: (k) async =>
            ++calls <= failures ? UpdateFailed(k, java) : _found(k),
        diagnostics: log,
        delay: (_) async {},
      );
      expect((await runner.updateAll()).failed, failed);
      expect(calls, failed == 0 ? 2 : 4);
      final entries = await log.entries();
      expect(entries, hasLength(failed));
      expect(entries.where(isUploadedEntry), isEmpty);
    }
  });

  test('a transient failure is retried with backoff, then works', () async {
    final key = mangaKeyOf('suwayomi:1', '/a');
    final waits = <Duration>[];
    var calls = 0;
    final runner = UpdateRunner(
      libraryKeys: () async => [key],
      check: (k) async => ++calls < 3
          ? UpdateFailed(k, Exception('ClientException: Connection reset'))
          : _found(k),
      delay: (d) async => waits.add(d),
    );
    final summary = await runner.updateAll();
    expect(calls, 3);
    expect(waits, const [Duration(seconds: 1), Duration(seconds: 2)]);
    expect(summary.failed, 0);
  });

  test('the default backoff really waits', () async {
    final key = mangaKeyOf('mangadex', '/a');
    var calls = 0;
    final runner = UpdateRunner(
      libraryKeys: () async => [key],
      check: (k) async =>
          ++calls < 2 ? UpdateFailed(k, TimeoutException('slow')) : _found(k),
      backoff: Duration.zero,
    );
    expect((await runner.updateAll()).failed, 0);
    expect(calls, 2);
  });

  test('a source error is not retried and is logged when it happens', () async {
    final log = DiagnosticsLog(MemoryBlobStore());
    // One source: checked one after the other.
    final first = mangaKeyOf('sy-builtin:6901', '/a');
    final second = mangaKeyOf('sy-builtin:6901', '/b');
    var now = DateTime.utc(2026, 10, 29, 9);
    var calls = 0;
    final runner = UpdateRunner(
      libraryKeys: () async => [first, second],
      check: (k) async {
        calls++;
        now = now.add(const Duration(minutes: 1));
        return UpdateFailed(k, StateError('Unknown source $k'));
      },
      diagnostics: log,
      clock: () => now,
      delay: (_) => fail('no retry for a source error'),
    );
    final summary = await runner.updateAll();
    expect(calls, 2);
    expect(summary.failed, 2);
    final entries = await log.entries();
    expect(entries.map((e) => e.kind), everyElement('updates.check'));
    // Each failure carries the time it happened, not the end of the run.
    expect(entries.map((e) => e.at).toSet(), hasLength(2));
  });

  test('a source that is not installed is skipped, not logged', () async {
    final log = DiagnosticsLog(MemoryBlobStore());
    final gone = [
      for (var i = 0; i < 4; i++) mangaKeyOf('sy-builtin:6901', '/g$i'),
    ];
    final fine = mangaKeyOf('mangadex', '/ok');
    final tried = <MangaKey>[];
    final runner = UpdateRunner(
      libraryKeys: () async => [...gone, fine],
      check: (k) async {
        tried.add(k);
        final id = splitMangaKey(k).$1;
        return id == 'mangadex'
            ? _found(k)
            : UpdateFailed(k, UnknownSourceError(id));
      },
      diagnostics: log,
      delay: (_) => fail('no retry for a missing source'),
    );
    final summary = await runner.updateAll();
    expect(tried.where(gone.contains), hasLength(1));
    expect(summary.failed, 0);
    expect(summary.unavailable, 4);
    expect(
      summary.message,
      'No new chapters \u00b7 4 from sources not installed',
    );
    // The summary already says so; a report per run is only noise.
    expect(await log.entries(), isEmpty);
  });

  test('a server that cannot be resolved stops its checks once', () async {
    final log = DiagnosticsLog(MemoryBlobStore());
    final suwayomi = [
      for (var i = 1; i <= 6; i++) mangaKeyOf('suwayomi:$i', '/m$i'),
    ];
    final dex = mangaKeyOf('mangadex', '/d');
    final tried = <MangaKey>{};
    var calls = 0;
    final runner = UpdateRunner(
      libraryKeys: () async => [...suwayomi, dex],
      check: (k) async {
        if (k == dex) return _found(k);
        tried.add(k);
        calls++;
        return UpdateFailed(k, Exception(_lookup));
      },
      diagnostics: log,
      delay: (_) async {},
    );
    final summary = await runner.updateAll();
    // Only the two in flight (2 per server) were tried: 3 times each, then
    // once per probe of the outage.
    expect(tried, hasLength(2));
    expect(calls, 2 * (3 + runner.outage.length));
    expect(summary.failed, 0);
    expect(summary.notChecked, 6);
    expect(summary.message, 'No new chapters · offline: 6 not checked');
    final entry = (await log.entries()).single;
    expect(entry.kind, 'updates.offline');
    expect(entry.sourceId, 'suwayomi');
    expect(entry.error, contains('Failed host lookup'));
    expect(entry.error, contains('6 not checked'));
  });

  test('summary text with failures and an offline server', () {
    expect(
      const UpdateSummary(
        newChapters: 2,
        manga: 1,
        failed: 3,
        notChecked: 4,
      ).message,
      '2 new chapters in 1 manga · 3 failed · offline: 4 not checked',
    );
  });
}
