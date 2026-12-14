#!/bin/bash

# ============================================================================
# build_web.sh -- the release web bundle in build/web, stamped with its build.
#
#   scripts/build_web.sh        KARTKA_BUILD defaults to the short HEAD sha
#   scripts/build_web.sh pub    only `flutter pub get`
#   scripts/build_web.sh compile    the build without its pub get (--no-pub)
#
# scripts/deploy.sh runs `pub` then `compile`, one capped call each: under
# load the whole build (pub get ~6 s + dart2js ~45 s + tool start) went over
# the 60 s cap (2026-12-14). No argument is both in one call (run.sh).
#
# The stamp is a <meta name="kartka-build" content="<sha>"> in index.html
# (and the KARTKA_BUILD dart define): scripts/deploy.sh reads it back from the
# wrapper to prove the served build is current. run.sh calls this too, so a
# launcher start re-stamps instead of dropping it. OAuth client ids come from
# ~/.config/kartka/oauth.json when it exists (--dart-define-from-file).
# ============================================================================

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT
readonly OAUTH_DEFINES="${HOME}/.config/kartka/oauth.json"

main() {
    local step="${1:-}" pub=()
    case "${step}" in
        "") ;;
        pub) cd "${ROOT}" && exec fvm flutter pub get ;;
        compile) pub=(--no-pub) ;;
        *) echo "error: unknown step: ${step}" >&2; exit 2 ;;
    esac
    local build="${KARTKA_BUILD:-$(git -C "${ROOT}" rev-parse --short HEAD)}"
    local -a defines=("--dart-define=KARTKA_BUILD=${build}")
    # versionCode = commit count, as on Android: reports name their build.
    local code version
    code="$(git -C "${ROOT}" rev-list --count "${build}" 2>/dev/null || echo 0)"
    version="$(sed -n 's/^version: *//p' "${ROOT}/pubspec.yaml")"
    defines+=("--dart-define=KARTKA_VERSION_CODE=${code}")
    defines+=("--dart-define=KARTKA_VERSION_NAME=${version%%+*}-${build}")
    # The shared app-errors reporter's stamp (crdt_sync_flutter installAppErrors).
    defines+=("--dart-define=APP_BUILD=${code}")
    defines+=("--dart-define=APP_VERSION=${version%%+*}-${build}")
    if [[ -f "${OAUTH_DEFINES}" ]]; then
        defines+=("--dart-define-from-file=${OAUTH_DEFINES}")
    fi
    cd "${ROOT}"
    # No wasm dry run: it compiles a second (wasm) build beside the JS one,
    # and that extra peak got the deploy OOM-killed in the shared capped slice.
    fvm flutter build web --release --no-wasm-dry-run "${pub[@]}" "${defines[@]}"
    local index="${ROOT}/build/web/index.html"
    sed -i '/<meta name="kartka-build"/d' "${index}"
    sed -i "0,/<head>/s||<head>\n  <meta name=\"kartka-build\" content=\"${build}\">|" "${index}"
    grep -q "name=\"kartka-build\" content=\"${build}\"" "${index}" ||
        { echo "error: could not stamp ${index}" >&2; exit 1; }
}

main "$@"
