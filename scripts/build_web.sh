#!/bin/bash

# ============================================================================
# build_web.sh -- the release web bundle in build/web, stamped with its build.
#
#   scripts/build_web.sh        KARTKA_BUILD defaults to the short HEAD sha
#   scripts/build_web.sh pub    only `flutter pub get`
#   scripts/build_web.sh compile    the build without its pub get (--no-pub)
#   scripts/build_web.sh fresh  exit 0 when build/web already is this build
#
# scripts/deploy.sh runs `pub` then `compile`, one capped call each: under
# load the whole build (pub get ~6 s + dart2js ~45 s + tool start) went over
# the 60 s cap (2026-12-14). No argument is both in one call (run.sh).
#
# The stamp is a <meta name="kartka-build" content="<sha>"> in index.html
# (and the KARTKA_BUILD dart define): scripts/deploy.sh reads it back from the
# wrapper to prove the served build is current. OAuth client ids come from
# ~/.config/kartka/oauth.json when it exists (--dart-define-from-file).
#
# run.sh asks `fresh` first and builds only when the answer is no: a launcher
# start compiled the page again each time (dart2js: ~45 s on the PC, minutes
# and over 1 GB on an 8 GB laptop). Each build writes what it was made from
# to build/web.inputs: the stamp, the commit and the OAuth file. `fresh` is
# yes when that line is the same now, the stamp is in index.html and no build
# input has uncommitted changes (git cannot name that state, so a build from
# local edits is never reused).
# ============================================================================

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT
readonly OAUTH_DEFINES="${HOME}/.config/kartka/oauth.json"
readonly INDEX="${ROOT}/build/web/index.html"
readonly BUILT_FROM="${ROOT}/build/web.inputs"
readonly INPUTS=(lib web assets pubspec.yaml pubspec.lock .fvmrc)

# inputs_line <build>: what a build is made from, as one line. Prints nothing
# when an input has uncommitted changes or git cannot tell.
inputs_line() {
    local dirty head oauth=none
    dirty="$(git -C "${ROOT}" status --porcelain -- "${INPUTS[@]}" 2>/dev/null)" || return 0
    [[ -z "${dirty}" ]] || return 0
    head="$(git -C "${ROOT}" rev-parse HEAD 2>/dev/null)" || return 0
    if [[ -f "${OAUTH_DEFINES}" ]]; then
        oauth="$(sha256sum < "${OAUTH_DEFINES}")"
        oauth="${oauth%% *}"
    fi
    printf '%s %s %s\n' "$1" "${head}" "${oauth}"
}

# is_fresh <build>: build/web is the stamped build of the inputs as they are.
is_fresh() {
    local now
    now="$(inputs_line "$1")"
    [[ -n "${now}" && -f "${BUILT_FROM}" && -f "${ROOT}/build/web/main.dart.js" ]] || return 1
    [[ "$(< "${BUILT_FROM}")" == "${now}" ]] || return 1
    grep -q "name=\"kartka-build\" content=\"$1\"" "${INDEX}" 2>/dev/null
}

main() {
    local step="${1:-}" pub=()
    case "${step}" in
        ""|fresh) ;;
        pub) cd "${ROOT}" && exec fvm flutter pub get ;;
        compile) pub=(--no-pub) ;;
        *) echo "error: unknown step: ${step}" >&2; exit 2 ;;
    esac
    local build="${KARTKA_BUILD:-$(git -C "${ROOT}" rev-parse --short HEAD)}"
    if [[ "${step}" == fresh ]]; then
        is_fresh "${build}" && exit 0
        exit 1
    fi
    local from
    from="$(inputs_line "${build}")"
    rm -f "${BUILT_FROM}"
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
    sed -i '/<meta name="kartka-build"/d' "${INDEX}"
    sed -i "0,/<head>/s||<head>\n  <meta name=\"kartka-build\" content=\"${build}\">|" "${INDEX}"
    grep -q "name=\"kartka-build\" content=\"${build}\"" "${INDEX}" ||
        { echo "error: could not stamp ${INDEX}" >&2; exit 1; }
    # Not when an input changed while the build ran: which one it compiled is
    # unknown.
    if [[ -n "${from}" && "$(inputs_line "${build}")" == "${from}" ]]; then
        printf '%s\n' "${from}" > "${BUILT_FROM}"
    fi
}

main "$@"
