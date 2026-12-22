#!/bin/bash
# Builds the public browser version into build/site (~/src/utils/site_app).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
flutter build web --release --csp --no-web-resources-cdn --no-source-maps \
    --base-href "${SITE_BASE:-/apps/kartka/}" --dart-define=SITE_APP=true \
    -t lib/site/main_site.dart -o build/site

# Only the public build is renamed, so the desktop window keeps its name.
about="Read your own CBZ, ZIP and image comics in the browser. Files never leave your device."
sed -i \
    -e 's|<title>kartka</title>|<title>Kartka: manga reader</title>|' \
    -e "s|A new Flutter project\.|$about|" \
    build/site/index.html build/site/manifest.json
sed -i 's|"name": "kartka"|"name": "Kartka: manga reader"|' build/site/manifest.json

# Flutter still writes this one map despite --no-source-maps.
rm -f build/site/flutter.js.map
