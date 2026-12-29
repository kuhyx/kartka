import 'dart:convert';

import 'package:kartka/platform/key_value_store.dart';
import 'package:kartka/source_health/eval/eval_sample.dart';

/// What an unfinished run already has, on this phone only: one entry per
/// checked source, so a closed app costs at most the sources in flight.
class EvalState {
  /// Keeps the entries in [kv].
  new(this.kv, {this.now = DateTime.now});

  /// Prefix of the finished sources' keys.
  static const samplePrefix = 'sourceHealth.eval.';

  /// Prefix of the started packages' keys.
  static const tryPrefix = 'sourceHealth.evalTry.';

  /// Older results are measured again.
  static const maxAge = Duration(days: 7);

  /// A package the app never came back from this often is left alone: the
  /// second time it ran without others ([suspects]), so it is to blame.
  static const maxTries = 2;

  /// Device-local store.
  final KeyValueStore kv;

  /// The clock.
  final DateTime Function() now;

  /// The packages in work, with their starts before this one.
  final _started = <String, int>{};

  /// The usable samples by source id; outdated ones are removed.
  Future<Map<String, SourceSample>> samples() async {
    final out = <String, SourceSample>{};
    final stored = await kv.entries(prefix: samplePrefix);
    for (final MapEntry(:key, :value) in stored.entries) {
      final sample = _decode(value);
      final at = sample?.record.probedAt;
      if (at == null || now().difference(at) > maxAge) {
        await kv.remove(key);
      } else {
        out[sample!.record.id] = sample;
      }
    }
    return out;
  }

  static SourceSample? _decode(String text) {
    try {
      return SourceSample.fromJson(jsonDecode(text));
    } on FormatException {
      return null;
    }
  }

  /// Keeps [sample].
  Future<void> add(SourceSample sample) =>
      kv.set('$samplePrefix${sample.record.id}', jsonEncode(sample.toJson()));

  /// The packages that were in work when the app died: one of them did it.
  Future<Set<String>> suspects() async => {
    for (final key in (await kv.entries(prefix: tryPrefix)).keys)
      key.substring(tryPrefix.length),
  };

  /// Counts a start of [pkg]; false when the app already died [maxTries]
  /// times while it ran.
  Future<bool> begin(String pkg) async {
    final key = '$tryPrefix$pkg';
    final tries = int.tryParse(await kv.get(key) ?? '') ?? 0;
    if (tries >= maxTries) return false;
    _started[pkg] = tries;
    await kv.set(key, '${tries + 1}');
    return true;
  }

  /// The app leaves the screen: if it ends there, no package is to blame.
  Future<void> pause() async {
    for (final MapEntry(key: pkg, value: tries) in {..._started}.entries) {
      await (tries == 0
          ? kv.remove('$tryPrefix$pkg')
          : kv.set('$tryPrefix$pkg', '$tries'));
    }
  }

  /// [pkg] is done, however it went.
  Future<void> end(String pkg) {
    _started.remove(pkg);
    return kv.remove('$tryPrefix$pkg');
  }

  /// Forgets the run, once it is published.
  Future<void> clear() async {
    for (final prefix in [samplePrefix, tryPrefix]) {
      for (final key in (await kv.entries(prefix: prefix)).keys) {
        await kv.remove(key);
      }
    }
  }
}
