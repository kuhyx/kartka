import 'package:kartka/app/feature.dart';
import 'package:kartka/core/source/source_provider.dart';
import 'package:kartka/sources/ehentai/ehentai_images.dart';
import 'package:kartka/sources/ehentai/ehentai_site.dart';
import 'package:kartka/sources/ehentai/ehentai_source.dart';

/// The E-Hentai part: the source and the finder of its images.
KartkaFeature ehentaiFeature(KartkaEnv env) {
  final site = EhentaiSite(env.platform.http);
  return KartkaFeature(
    id: 'source-ehentai',
    services: [
      StaticSourceProvider([EhentaiSource(site)]),
      EhentaiImages(site),
    ],
  );
}
