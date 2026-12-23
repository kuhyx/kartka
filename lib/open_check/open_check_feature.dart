import 'package:kartka/app/feature.dart';
import 'package:kartka/app/until_foreground.dart';
import 'package:kartka/core/repositories/repositories.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/core/source/stand_in.dart';
import 'package:kartka/library/library_repositories.dart';
import 'package:kartka/migration/dedupe/dupe_facts.dart';
import 'package:kartka/migration/first_value.dart';
import 'package:kartka/open_check/manga_opener.dart';
import 'package:kartka/open_check/open_check.dart';
import 'package:kartka/platform/extension_runtime.dart';
import 'package:kartka/platform/image_headers.dart';
import 'package:kartka/platform/page_image.dart';
import 'package:kartka/reader/data/source_lookup.dart';

/// The open-check part: opens every library manga when a PC asks for it.
/// It has no screen, and without a request it costs one file read per launch.
/// [pace] is [OpenCheck.pace].
KartkaFeature openCheckFeature(
  KartkaEnv env, {
  Duration pace = const Duration(seconds: 2),
}) {
  final sources = SourceLookup(() => env.registry.all<SourceProvider>());
  // The library starts the check, so its repositories are there by then.
  LibraryRepositories repos() => env.registry.maybe<LibraryRepositories>()!;
  return KartkaFeature(
    id: 'open-check',
    services: [
      OpenCheck(
        files: env.platform.diagnostics,
        pace: pace,
        onScreen: untilForeground,
        library: () => firstValue(repos().library.watch()),
        // Behind whatever kuhy opens meanwhile.
        open: (entry, {newest = false}) => runAsAhead(
          () => MangaOpener(
            findSource: sources.find,
            stored: (key) async =>
                await env.registry.maybe<DupeFactsLookup>()?.of(key),
            progress: (key) => firstValue(repos().progress.watch(key)),
            downloads: env.registry.maybe<DownloadRepository>(),
            standIns: env.registry.maybe<StandInPages>(),
            loadImage: PageImageLoader(
              http: env.platform.http,
              blobs: env.platform.blobs,
              imageHeaders: env.registry.all<ImageHeaders>(),
              extensions: env.platform.extensions,
            ).load,
          ).open(entry, newest: newest),
          cancellable: false,
        ),
      ),
    ],
  );
}
