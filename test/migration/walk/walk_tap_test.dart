import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/app/feature.dart';
import 'package:kartka/core/models/models.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/core/source/user_quiet.dart';
import 'package:kartka/migration/better/better_wiring.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/memory/memory_platform.dart';

import '../../reader/support/phone_limiter.dart';
import '../fakes.dart';

/// The entries' own source behind the phone's limiter: MangaFire, whose
/// list of 495 chapters is three requests, 200 chapters each. The first
/// tells how many more there are; these are then sent all at once.
class _MangaFire extends ScriptedSource {
  new(this.phone) : super('old');

  final PhoneLimiter phone;

  /// Set by `cancelAhead`.
  bool cancelled = false;

  Future<void> _request() async {
    if (isAheadCall && !isAheadKept) {
      // Cancelled while it waits: it never leaves for the site.
      await phone.request(cancelled: () => cancelled);
      if (cancelled) throw const ExtensionCallCancelled();
    } else {
      await phone.request();
    }
  }

  @override
  Future<MangaDetails> details(String mangaUrl) async {
    await _request();
    return MangaDetails(sourceId: 'old', url: mangaUrl, title: 'Cat');
  }

  @override
  Future<List<ChapterInfo>> chapters(String mangaUrl) async {
    await _request();
    await Future.wait([_request(), _request()]);
    return chaptersOf(mangaUrl, [1, 2, 3]);
  }
}

/// Opens the migration screen on two entries, skips [skips] of them, goes
/// back [stay] ms later and taps a chapter 300 ms after that. Returns the
/// milliseconds from the tap to the page list and to page 1.
({int list, int page}) _open({required int stay, int skips = 0}) =>
    fakeAsync((async) {
      void wait(int ms) => async.elapse(Duration(milliseconds: ms));
      final now = async.getClock(DateTime.utc(2026)).now;
      final quiet = UserQuiet(now: now);
      final phone = PhoneLimiter(now);
      final source = _MangaFire(phone);
      final registry = KartkaRegistry.build(memoryPlatform(), [
        (_) => KartkaFeature(
          id: 'deps',
          services: [
            quiet,
            StaticSourceProvider([source]),
          ],
        ),
      ]);
      final world = World();
      for (var i = 0; i < 5; i++) {
        world.add('Cat $i').ignore();
      }
      wait(0);
      quiet.touched();
      final walk = migrationWalk(
        registry,
        world.deps,
        cancelAhead: () => source.cancelled = true,
      ).controller;
      walk.load().ignore();
      for (var i = 0; i < skips; i++) {
        wait(400);
        quiet.touched();
        walk.skip();
      }
      wait(stay);
      quiet.touched();
      walk.leave();
      wait(300);
      walk.dispose();
      quiet.touched();
      final start = now();
      DateTime? listed;
      DateTime? shown;
      runAsShown(() async {
        await phone.request(); // The page list.
        listed = now();
        await phone.request(); // Page 1.
        shown = now();
      }).ignore();
      wait(30000);
      expect(
        phone.sent.where((at) => !at.isBefore(start)),
        hasLength(2),
        reason: 'the screen left asks nothing more',
      );
      return (
        list: listed!.difference(start).inMilliseconds,
        page: shown!.difference(start).inMilliseconds,
      );
    });

/// The slowest open over stays of 0-4 s on the migration screen.
({int list, int page}) _slowest({int skips = 0}) => [
  for (var ms = 0; ms < 4000; ms += 50) _open(stay: ms, skips: skips),
].reduce((a, b) => (list: max(a.list, b.list), page: max(a.page, b.page)));

/// "open to page 1 waited on pages" on the phone (d4a6f1c5, 971debc8): the
/// migration screen was left a moment before the tap, and its reads of the
/// manga's own source held the source's 2 requests a second.
void main() {
  test('a chapter tapped after the migration screen opens within 1 s', () {
    expect(_slowest().page, lessThan(1000));
  });

  // "open waited on pages" (4737fcec): the page list alone took over 1 s.
  test('its page list alone does not wait on the reads of the screen', () {
    expect(_slowest().list, lessThan(500));
    expect(_slowest(skips: 3).list, lessThan(500));
  });

  test('so does one tapped after a few entries were skipped', () {
    expect(_slowest(skips: 3).page, lessThan(1000));
  });
}
