#!/bin/bash

# ============================================================================
# build_web_split.sh -- the web build as calls under 60 s (sourced by
# build_web.sh, never run).
#
# `flutter build web` compiles in one go: Dart to kernel (~14 s), then kernel
# to JavaScript (~28 s). On a loaded PC that went over the 60 s cap and the
# deploy stopped (2026-12-23). Flutter cannot split it, dart2js can. So
# Flutter builds the page around an empty main() and prints how it calls
# dart2js; the steps after that make the same calls for the real main.dart.
#
#   shell    the page, its assets and fonts, with an empty app
#   kernel   lib/ to kernel
#   world    dart2js: what the app reaches
#   types    dart2js: type inference
#   js       dart2js: writes main.dart.js
#   finish   puts it in the page, stamps it, swaps it in as build/web
#
# build/web stays the old, working build until `finish`. Icon fonts are
# whole here: Flutter would cut them to the icons of the empty app.
# Uses the names and functions of build_web.sh.
# ============================================================================

readonly SPLIT_STEPS=(shell kernel world types js finish)
readonly SPLIT="${ROOT}/build/web_split"
readonly SPLIT_JS="${SPLIT}/main.dart.js"

split_die() { echo "error: $1" >&2; exit 1; }

# Flutter's own build dir of the empty app: its main.dart imports shell.dart.
shell_dir() {
    local main
    for main in "${ROOT}"/.dart_tool/flutter_build/*/main.dart; do
        if grep -qF "${SPLIT}/shell.dart" "${main}" 2>/dev/null; then
            dirname "${main}"
            return
        fi
    done
    split_die "Flutter left no build dir for ${SPLIT}/shell.dart"
}

# One `executing: <dart> compile js ...` line for each of the two phases.
# Flutter prints none when nothing changed: the last ones stay, in its dir.
split_shell() {
    local dir log="${SPLIT}/shell.log"
    mkdir -p "${SPLIT}"
    printf 'void main() {}\n' > "${SPLIT}/shell.dart"
    fvm flutter build web --release --no-wasm-dry-run --no-pub --verbose \
        --no-tree-shake-icons --target="${SPLIT}/shell.dart" \
        --output="${SPLIT}/web" > "${log}" 2>&1 ||
        { tail -n 40 "${log}" >&2; split_die "the page did not build"; }
    dir="$(shell_dir)"
    if grep -q 'executing: .* compile js ' "${log}"; then
        sed -n 's/.*executing: \(.* compile js .*\)/\1/p' "${log}" > "${dir}/dart2js.calls"
    fi
    [[ -s "${dir}/dart2js.calls" ]] || split_die "Flutter showed no dart2js call (${log})"
}

# dart2js_call <kernel|js>: Flutter's call for that phase into CALL, less its
# in and out files, plus the app's defines.
dart2js_call() {
    local calls word
    local -a words
    calls="$(shell_dir)/dart2js.calls"
    if [[ "$1" == kernel ]]; then
        calls="$(grep -e ' --cfe-only ' "${calls}" | tail -n 1)"
    else
        calls="$(grep -v -e ' --cfe-only ' "${calls}" | tail -n 1)"
    fi
    [[ -n "${calls}" ]] || split_die "no $1 call of dart2js; delete ${SPLIT} and $(shell_dir)"
    read -ra words <<< "${calls}"
    CALL=()
    local skip=no
    for word in "${words[@]::${#words[@]}-1}"; do
        if [[ "${skip}" == yes ]]; then skip=no
        elif [[ "${word}" == -o ]]; then skip=yes
        else CALL+=("${word}"); fi
    done
    CALL+=("${DEFINES[@]/#/-D}")
    if [[ -f "${OAUTH_DEFINES}" ]]; then
        mapfile -t -O "${#CALL[@]}" CALL < \
            <(jq -r 'to_entries[] | "-D\(.key)=\(.value)"' "${OAUTH_DEFINES}")
    fi
}

split_kernel() {
    local dir
    dir="$(shell_dir)"
    rm -f "${SPLIT}"/{app.dill,from,build,world.data,global.data} "${SPLIT_JS}"*
    inputs_line "${BUILD}" > "${SPLIT}/from"
    cp "${dir}/web_plugin_registrant.dart" "${SPLIT}/"
    sed "s|^import '[^']*shell\.dart' as entrypoint;|import 'package:kartka/main.dart' as entrypoint;|" \
        "${dir}/main.dart" > "${SPLIT}/main.dart"
    grep -q "^import 'package:kartka/main.dart' as entrypoint;" "${SPLIT}/main.dart" ||
        split_die "Flutter's main.dart has a new form: ${dir}/main.dart"
    dart2js_call kernel
    "${CALL[@]}" -o "${SPLIT}/app.dill" "${SPLIT}/main.dart"
    printf '%s\n' "${BUILD}" > "${SPLIT}/build"
}

# split_stage <dart2js stage> <file it reads> <file it writes>
split_stage() {
    [[ "$(cat "${SPLIT}/build" 2>/dev/null)" == "${BUILD}" && -s "$2" ]] ||
        split_die "run the steps before this one first, for ${BUILD}: ${SPLIT_STEPS[*]}"
    rm -f "$3"
    dart2js_call js
    # The two data stages take -o as the start of a file name, and the last one
    # reads world.data and global.data next to main.dart.js.
    local out="${SPLIT}/"
    [[ "$3" != "${SPLIT_JS}" ]] || out="${SPLIT_JS}"
    "${CALL[@]}" "--stage=$1" -o "${out}" "${SPLIT}/app.dill"
    [[ -s "$3" ]] || split_die "dart2js $1 did not write $3"
}

split_finish() {
    local new="${ROOT}/build/web.new"
    [[ "$(cat "${SPLIT}/build" 2>/dev/null)" == "${BUILD}" && -s "${SPLIT_JS}" ]] ||
        split_die "no main.dart.js of ${BUILD}; run the steps before this one"
    rm -rf "${new}"
    cp -R "${SPLIT}/web" "${new}"
    cp "${SPLIT_JS}" "${new}/"
    stamp_index "${new}/index.html"
    rm -rf "${BUILT_FROM}" "${ROOT}/build/web"
    mv "${new}" "${ROOT}/build/web"
    note_inputs "$(< "${SPLIT}/from")"
}

# split_step <name>: one step; a build/web that is this build already is kept.
split_step() {
    if is_fresh "${BUILD}"; then
        echo "build/web is ${BUILD} already"
        return
    fi
    case "$1" in
        shell) split_shell ;;
        kernel) split_kernel ;;
        world) split_stage closed-world "${SPLIT}/app.dill" "${SPLIT}/world.data" ;;
        types) split_stage global-inference "${SPLIT}/world.data" "${SPLIT}/global.data" ;;
        js) split_stage codegen-emit-js "${SPLIT}/global.data" "${SPLIT_JS}" ;;
        finish) split_finish ;;
    esac
}
