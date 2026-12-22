/// Whether this is the public browser build at kuhy.duckdns.org/apps/kartka/.
///
/// That build has no backend: it reads only files the visitor opens, and keeps
/// them in the visitor's own browser. `scripts/build_site_app.sh` sets this
/// and starts it from `lib/site/main_site.dart`. A const, so the compiler
/// drops what the build cannot use.
library;

import 'package:kartka/app/feature.dart';

/// True only in the public browser build.
const bool siteApp = bool.fromEnvironment('SITE_APP');

/// The tabs the shell shows. The public build has local files only, so
/// Updates and Sources (both about online sources) are left out.
const List<KartkaTab> shellTabs = siteApp
    ? [KartkaTab.library, KartkaTab.browse, KartkaTab.more]
    : KartkaTab.values;
