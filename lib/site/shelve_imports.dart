/// In the public build an imported manga goes straight onto the library shelf:
/// opening your own file is the whole point of the visit.
library;

import 'dart:async';

import 'package:kartka/core/models/library_entry.dart';
import 'package:kartka/core/models/manga_key.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/sources/local/local_library.dart';
import 'package:kartka/sources/local/local_source.dart';

/// Adds every manga that appears in [local] from now on to [shelf]. Manga
/// already imported are left alone, so one removed from the shelf stays off.
Future<StreamSubscription<LocalIndex>> shelveImports(
  LocalLibrary local,
  LibraryRepository shelf, {
  DateTime Function() clock = DateTime.now,
}) async {
  final known = {for (final m in (await local.load()).manga) m.url};
  final source = LocalSource(local);
  return local.changes.listen((index) async {
    final added = [
      for (final m in index.manga)
        if (known.add(m.url)) m.url,
    ];
    known.retainAll({for (final m in index.manga) m.url});
    for (final url in added) {
      final details = await source.details(url);
      final now = clock().toUtc();
      await shelf.upsert(
        LibraryEntry(
          key: mangaKeyOf(LocalSource.id, url),
          sourceId: LocalSource.id,
          mangaUrl: url,
          title: details.title,
          coverUrl: details.coverUrl,
          addedAt: now,
          updatedAt: now,
        ),
      );
    }
  });
}
