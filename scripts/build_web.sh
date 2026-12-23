#!/bin/bash

# ============================================================================
# build_web.sh -- the release web bundle in build/web, stamped with its build.
#
#   scripts/build_web.sh        KARTKA_BUILD defaults to the short HEAD sha
#   scripts/build_web.sh pub    only `flutter pub get`
#   scripts/build_web.sh <step>     one of shell kernel world types js finish: the
#                                   same build in calls under 60 s, in this order
#   scripts/build_web.sh steps      prints those names (lib/build_web_split.sh)
#   scripts/build_web.sh fresh  exit 0 when build/web already is this build
#
# scripts/deploy.sh runs `pub`, then each step, one capped call each: on a
# loaded PC the compile alone went over the 60 s cap (2026-12-23). No argument
# is Flutter's own build in one call (run.sh); it cuts icon fonts to size too.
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
# shellcheck source=lib/build_web_split.sh
source "${ROOT}/scripts/lib/build_web_split.sh"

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

# stamp_index <index.html>: names the build in the page.
stamp_index() {
    sed -i '/<meta name="kartka-build"/d' "$1"
    sed -i "0,/<head>/s||<head>\n  <meta name=\"kartka-build\" content=\"${BUILD}\">|" "$1"
    grep -q "name=\"kartka-build\" content=\"${BUILD}\"" "$1" ||
        { echo "error: could not stamp $1" >&2; exit 1; }
}

# note_inputs <inputs_line before the build>: writes build/web.inputs. Not
# when an input changed while the build ran: which one it compiled is unknown.
note_inputs() {
    if [[ -n "$1" && "$(inputs_line "${BUILD}")" == "$1" ]]; then
        printf '%s\n' "$1" > "${BUILT_FROM}"
    fi
}

# Sets DEFINES (KEY=VALUE), without the OAuth ids.
set_defines() {
    # versionCode = commit count, as on Android: reports name their build.
    local code version
    code="$(git -C "${ROOT}" rev-list --count "${BUILD}" 2>/dev/null || echo 0)"
    version="$(sed -n 's/^version: *//p' "${ROOT}/pubspec.yaml")"
    DEFINES=(
        "KARTKA_BUILD=${BUILD}"
        "KARTKA_VERSION_CODE=${code}"
        "KARTKA_VERSION_NAME=${version%%+*}-${BUILD}"
        # The shared app-errors reporter's stamp (crdt_sync_flutter installAppErrors).
        "APP_BUILD=${code}"
        "APP_VERSION=${version%%+*}-${BUILD}"
    )
}

# Flutter's own build, in one call.
build_whole() {
    local from
    from="$(inputs_line "${BUILD}")"
    rm -f "${BUILT_FROM}"
    local -a defines=("${DEFINES[@]/#/--dart-define=}")
    if [[ -f "${OAUTH_DEFINES}" ]]; then
        defines+=("--dart-define-from-file=${OAUTH_DEFINES}")
    fi
    # No wasm dry run: it compiles a second (wasm) build beside the JS one,
    # and that extra peak got the deploy OOM-killed in the shared capped slice.
    fvm flutter build web --release --no-wasm-dry-run "${defines[@]}"
    stamp_index "${INDEX}"
    note_inputs "${from}"
}

main() {
    local step="${1:-}"
    cd "${ROOT}"
    BUILD="${KARTKA_BUILD:-$(git -C "${ROOT}" rev-parse --short HEAD)}"
    set_defines
    case "${step}" in
        "") build_whole ;;
        pub) exec fvm flutter pub get ;;
        fresh) is_fresh "${BUILD}" || exit 1 ;;
        steps) echo "${SPLIT_STEPS[*]}" ;;
        *)
            [[ " ${SPLIT_STEPS[*]} " == *" ${step} "* ]] ||
                { echo "error: unknown step: ${step}" >&2; exit 2; }
            split_step "${step}"
            ;;
    esac
}

main "$@"
