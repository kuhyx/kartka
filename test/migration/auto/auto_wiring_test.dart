import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kartka/browse/source_registry.dart';
import 'package:kartka/core/source/manga_source.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/migration/auto/auto_wiring.dart';

import '../fakes.dart';

class _Late implements SourceProvider {
  final out = StreamController<List<MangaSource>>();

  @override
  Stream<List<MangaSource>> watch() => out.stream;
}

void main() {
  test('waits for a provider that lists late', () async {
    final late = _Late();
    final got = settledSources(
      SourceRegistry([
        late,
        StaticSourceProvider([ScriptedSource('a')]),
      ]),
    );
    await pumpEventQueue();
    late.out.add([ScriptedSource('b')]);
    expect([
      for (final s in (await got)!) s.ref.id,
    ], unorderedEquals(['a', 'b']));
  });

  test('null when a provider never lists in time', () async {
    final got = await settledSources(
      SourceRegistry([_Late()]),
      timeout: const Duration(milliseconds: 10),
    );
    expect(got, isNull);
  });
}
