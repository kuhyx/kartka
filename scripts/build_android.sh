#!/bin/bash
# shellcheck source-path=SCRIPTDIR

# ============================================================================
# build_android.sh -- build the arm64 APK in steps that each fit a 60 s cap.
#
#   scripts/build_android.sh [release|profile] [step]
#
# Steps, in cold-build order (each one resumable, each < 60 s under
# `CAP_MEM=4G CAP_CPU_PCT=20 ~/.claude/scripts/capped.sh`):
#   config   pub get, gradlew, local.properties; nothing on a warm tree
#   kernel   Dart front end (`flutter assemble kernel_snapshot_program`). Its
#            own call: after a pubspec change at load 25 it took 59 s, and
#            `config` in the same call put it past 60 s (30.12.2026)
#   snapshot gen_snapshot alone (`flutter assemble android_aot_bundle_<mode>_...`,
#            the only AOT names assemble lists)
#   warm     reads the jars Gradle opens (JARS) into memory in one go. Gradle
#            itself reads them in small pieces: on a busy disk that alone took
#            the 60 s of `aot` (55 s, 14 s of them CPU; 30.12.2026)
#   aot      Flutter assets (Gradle compileFlutterBuild<Mode>; with the
#            snapshot step in one call it ran past 60 s under load)
#   kotlin   plugin + app Kotlin sources (Gradle compile<Mode>Kotlin), the
#            larger half of `java` (on a loaded machine the two together
#            ran past 60 s after an app .kt change)
#   java     plugin + app JVM sources (Gradle; the app's R class needs the
#            Flutter assets, hence after aot)
#   res      manifests + linked resources + generated keep rules (Gradle
#            process<Mode>Resources, merge<Mode>GeneratedProguardFiles): the
#            rest of what R8 waits on, so `r8` is R8 alone (on a loaded
#            machine the two together ran past 60 s)
#   r8       shrink + dex (Gradle minify<Mode>WithR8; release only). 57 s
#            when Kotlin/Java code, a library or a keep rule changed, else
#            16 s: a new commit alone does not run R8 (android/r8_inputs.gradle)
#   apk      package + sign (Gradle :app:assemble<Mode>); the default step.
#            It runs whatever earlier step is out of date, so on a warm tree
#            (or uncapped, as ./run.sh android does) it is the whole build.
#   extapi   release only: R8 left the extension host API open
#            (scripts/check_ext_api_open.py, needs baksmali)
#   gradle <args>   any Gradle task with the same props (e.g. `-m <task>`)
#
# Output: build/app/outputs/flutter-apk/app-<mode>.apk. Only arm64 is built
# (the phone is arm64); the Gradle props and Dart defines mirror what
# `flutter build apk --target-platform android-arm64` passes (flutter_tools
# lib/src/android/gradle.dart, gradle/src/main/kotlin/tasks/
# BaseFlutterTaskHelper.kt), so `kernel` shares flutter assemble's cache with
# the Gradle task. OAuth client ids come from ~/.config/kartka/oauth.json
# when it exists, exactly as run.sh passes them (--dart-define-from-file).
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly ROOT="${SCRIPT_DIR%/scripts}"
readonly OAUTH_DEFINES="${HOME}/.config/kartka/oauth.json"
readonly TARGET_PLATFORM="android-arm64"
# ~/.gradle/gradle.properties asks for a 5 GiB heap and beats the project
# file; a -D on the command line beats both. R8 runs in this JVM, so the heap
# bounds it; 1.5 GiB leaves room under the 4 GiB scope for frontend_server /
# gen_snapshot.
# C1 only (as android/gradle.properties asks, which this -D overrides): R8
# is short-lived and C2 compiling it cost more than it saved. Same load,
# alternating runs: R8 43-51 s with it, 55-61 s (twice past 60 s) without.
# SerialGC for the same reason: a full R8 step took 114 s of CPU with it and
# 144 s, all that 60 s of the cap give, with the default G1 (30.12.2026).
readonly GRADLE_JVMARGS="-Xmx1536m -XX:MaxMetaspaceSize=768m -XX:ReservedCodeCacheSize=192m -XX:TieredStopAtLevel=1 -XX:+UseSerialGC"
# The JDK flutter_tools hands Gradle (`flutter config --jdk-dir`); the system
# default (27) fails AGP's jlink transform.
readonly FLUTTER_SETTINGS="${HOME}/.config/flutter/settings"

# shellcheck source=lib/signing.sh
source "${SCRIPT_DIR}/lib/signing.sh"

# The jars Gradle had open in earlier steps, one path a line; `warm` reads them.
readonly JARS="${ROOT}/build/gradle-jars.txt"

log() { printf '==> %s\n' "$1"; }
die() { printf 'error: %s\n' "$1" >&2; exit 1; }

usage() { sed -n '4,34p' "$0"; exit "${1:-0}"; }

# pub get + gradlew + local.properties, only when missing or stale.
# local.properties carries versionName/versionCode from pubspec.yaml and the
# SDK .fvmrc names. flutter leaves it alone when nothing in it changes, so its
# date is set here: without that a pubspec newer than the file (any pull) ran
# this step on every later build.
ensure_config() {
    local props="${ROOT}/android/local.properties"
    if [[ -x "${ROOT}/android/gradlew" && -f "${ROOT}/.dart_tool/package_config.json" &&
        "$props" -nt "${ROOT}/pubspec.yaml" && "$props" -nt "${ROOT}/pubspec.lock" &&
        "$props" -nt "${ROOT}/.fvmrc" ]]; then
        return
    fi
    log "flutter build apk --config-only (pub get, gradlew, local.properties)"
    (cd "${ROOT}" && fvm flutter build apk --config-only >/dev/null)
    touch "$props"
}

b64() { printf '%s' "$1" | base64 -w0; }

# The -Pdart-defines value flutter_tools would compute: the OAuth file's
# entries, then FLUTTER_BUILD_NAME/NUMBER and the SDK identity, each
# base64("KEY=VALUE"), comma-joined.
dart_defines() {
    local -a defs=()
    local key value version
    if [[ -f "${OAUTH_DEFINES}" ]]; then
        while IFS=$'\t' read -r key value; do
            defs+=("$(b64 "${key}=${value}")")
        done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' "${OAUTH_DEFINES}")
    fi
    version="$(sed -n 's/^version: *//p' "${ROOT}/pubspec.yaml")"
    # What `flutter --version --machine` prints, read from the file the SDK
    # keeps it in: a flutter run costs seconds of each step's 60 s.
    local sdk_json
    sdk_json="$(local_prop flutter.sdk)/bin/cache/flutter.version.json"
    [[ -f "${sdk_json}" ]] || die "no SDK version file: ${sdk_json}"
    local -A sdk=()
    while IFS=$'\t' read -r key value; do sdk[$key]="$value"; done < <(
        jq -r 'to_entries[] | "\(.key)\t\(.value)"' "${sdk_json}")
    defs+=("$(b64 "KARTKA_BUILD=${KARTKA_BUILD}")")
    # The running app stamps these on every report (slow waits, errors).
    defs+=("$(b64 "KARTKA_VERSION_CODE=${KARTKA_VERSION_CODE}")")
    defs+=("$(b64 "KARTKA_VERSION_NAME=${version%%+*}-${KARTKA_BUILD}")")
    # The shared app-errors reporter's stamp (crdt_sync_flutter installAppErrors).
    defs+=("$(b64 "APP_BUILD=${KARTKA_VERSION_CODE}")")
    defs+=("$(b64 "APP_VERSION=${version%%+*}-${KARTKA_BUILD}")")
    defs+=("$(b64 "FLUTTER_BUILD_NAME=${version%%+*}")")
    defs+=("$(b64 "FLUTTER_BUILD_NUMBER=${version##*+}")")
    defs+=("$(b64 "FLUTTER_VERSION=${sdk[frameworkVersion]}")")
    defs+=("$(b64 "FLUTTER_CHANNEL=${sdk[channel]}")")
    defs+=("$(b64 "FLUTTER_GIT_URL=${sdk[repositoryUrl]}")")
    defs+=("$(b64 "FLUTTER_FRAMEWORK_REVISION=${sdk[frameworkRevision]:0:10}")")
    defs+=("$(b64 "FLUTTER_ENGINE_REVISION=${sdk[engineRevision]:0:10}")")
    defs+=("$(b64 "FLUTTER_DART_VERSION=${sdk[dartSdkVersion]}")")
    local IFS=,
    printf '%s\n' "${defs[*]}"
}

# Value of a key in android/local.properties (sdk.dir, flutter.sdk).
local_prop() { sed -n "s/^$1=//p" "${ROOT}/android/local.properties"; }

# Adds the jars this checkout's Gradle has open to JARS, until it is killed.
note_jars() {
    local pid
    mkdir -p "${JARS%/*}"
    touch "${JARS}"
    while sleep 4; do
        for pid in $(pgrep -x java); do
            [[ "$(readlink "/proc/${pid}/cwd")" == "${ROOT}/android" ]] || continue
            find "/proc/${pid}/fd" -lname '*.jar' -printf '%l\n' 2>/dev/null
        done | sort -u - "${JARS}" -o "${JARS}" || true
    done
}

# Reads the jars of JARS that are still there, and forgets the others.
warm() {
    [[ -s "${JARS}" ]] || return 0
    local jar
    local -a there=()
    while IFS= read -r jar; do
        if [[ -f "$jar" ]]; then there+=("$jar"); fi
    done <"${JARS}"
    ((${#there[@]})) || return 0
    printf '%s\n' "${there[@]}" >"${JARS}"
    xargs -a "${JARS}" -d '\n' -r -n 16 -P 8 cat >/dev/null
}

gradle() {
    local sdk ndks noter rc=0
    sdk="$(local_prop sdk.dir)"
    ndks="$(find "${sdk}/ndk" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | sort | paste -sd,)"
    local jdk="${JAVA_HOME:-}"
    if [[ -f "${FLUTTER_SETTINGS}" ]]; then
        jdk="$(jq -r --arg d "$jdk" '.["jdk-dir"] // $d' "${FLUTTER_SETTINGS}")"
    fi
    if [[ -n "$jdk" ]]; then export JAVA_HOME="$jdk" PATH="${jdk}/bin:${PATH}"; fi
    note_jars &
    noter=$!
    (cd "${ROOT}/android" && ./gradlew --no-daemon \
        "-Dorg.gradle.jvmargs=${GRADLE_JVMARGS}" \
        "-Ptarget-platform=${TARGET_PLATFORM}" -Ptarget=lib/main.dart \
        -Pbase-application-name=android.app.Application \
        "-Pdart-defines=${DEFINES}" -Pdart-obfuscation=false \
        -Ptrack-widget-creation=true -Ptree-shake-icons=true \
        "-PkartkaBuild=${KARTKA_BUILD}" "-PkartkaVersionCode=${KARTKA_VERSION_CODE}" \
        "-Pflutter.androidSdkRoot=${sdk}" "-Pflutter.installedNdkVersions=${ndks}" \
        "$@") || rc=$?
    kill "$noter" 2>/dev/null || true
    return "$rc"
}

# One flutter assemble target alone (the Dart front end, gen_snapshot), with
# the exact -d set the Gradle task passes so both share one build prefix (then
# `aot` skips both). Own depfile per step: the Gradle task's flutter_build.d
# drives its up-to-date check.
assemble() {
    local depfile="$1" target="$2"
    local min_sdk app_min
    min_sdk="$(sed -n 's/.*val minSdkVersion: Int = \([0-9]*\).*/\1/p' \
        "$(local_prop flutter.sdk)/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt")"
    [[ -n "$min_sdk" ]] || die "cannot read flutter.minSdkVersion from the SDK"
    # Gradle passes the app's own minSdk. With the SDK's 24 here `aot` shared
    # nothing: it compiled all Dart code again and ran past its 60 s.
    app_min="$(sed -n 's/^ *minSdk = maxOf(flutter\.minSdkVersion, \([0-9]*\)).*/\1/p' \
        "${ROOT}/android/app/build.gradle.kts")"
    [[ -n "$app_min" ]] || die "cannot read minSdk from android/app/build.gradle.kts"
    if ((app_min > min_sdk)); then min_sdk="$app_min"; fi
    local out="${ROOT}/build/app/intermediates/flutter/${MODE}"
    (cd "${ROOT}" && fvm flutter --quiet assemble --no-version-check \
        --depfile "${out}/${depfile}" --output "${out}" \
        -dTargetFile=lib/main.dart -dTargetPlatform=android \
        "-dBuildMode=${MODE}" -dTrackWidgetCreation=true -dTreeShakeIcons=true \
        "--DartDefines=${DEFINES}" -dFlavor= \
        "-dAndroidArchs=${TARGET_PLATFORM}" "-dMinSdkVersion=${min_sdk}" \
        "${target}")
}

run_step() {
    local name="$1" t0=$SECONDS
    case "$1" in
        config) ;;  # main has run ensure_config, as before every step
        kernel) assemble kernel_step.d kernel_snapshot_program ;;
        snapshot) assemble snapshot_step.d "android_aot_bundle_${MODE}_${TARGET_PLATFORM}" ;;
        warm) warm ;;
        aot) gradle ":app:compileFlutterBuild${CAP_MODE}" ;;
        kotlin) gradle ":app:compile${CAP_MODE}Kotlin" ;;
        java) gradle ":app:compile${CAP_MODE}JavaWithJavac" ;;
        res)
            gradle ":app:process${CAP_MODE}Resources" \
                ":app:process${CAP_MODE}ManifestForPackage" \
                ":app:merge${CAP_MODE}GeneratedProguardFiles"
            ;;
        r8)
            # Flutter enables minify on the release build type only.
            if [[ "$MODE" == release ]]; then gradle ":app:minify${CAP_MODE}WithR8"; fi
            ;;
        apk)
            gradle ":app:assemble${CAP_MODE}"
            # The Pixel's app is debug-signed: add the rotation lineage.
            if [[ "$MODE" == release && -f "$(key_props_file)" ]]; then
                local apk="${ROOT}/build/app/outputs/flutter-apk/app-release.apk"
                sign_rotated "$apk" || die "rotation signing failed"
                check_apk_signer "$apk" || die "release APK signer check failed"
            fi
            ;;
        extapi)
            # Release only: R8 must leave the extension host API open
            # (android/app/proguard-rules.pro). Own step: ~18 s.
            if [[ "$MODE" == release ]]; then
                command -v baksmali >/dev/null || die "baksmali missing (pacman: smali)"
                python3 "${ROOT}/scripts/check_ext_api_open.py" \
                    "${ROOT}/build/app/outputs/flutter-apk/app-release.apk" \
                    "${ROOT}/build/app/tmp/kotlin-classes/release" ||
                    die "R8 sealed the extension host API"
            fi
            ;;
        gradle) shift; gradle "$@" ;;
        *) usage 2 >&2 ;;
    esac
    log "${name} done in $((SECONDS - t0)) s"
}

main() {
    [[ "${1:-}" == -h || "${1:-}" == --help ]] && usage
    MODE="${1:-release}"
    local step="${2:-apk}"
    case "$MODE" in
        release) CAP_MODE=Release ;;
        profile) CAP_MODE=Profile ;;
        *) usage 2 >&2 ;;
    esac
    readonly MODE CAP_MODE
    if ! command -v jq >/dev/null 2>&1; then
        log "installing jq"
        sudo pacman -S --needed --noconfirm jq
    fi
    ensure_config
    # Every APK names its commit: versionName <pubspec>-<sha>, versionCode =
    # commit count (monotonic on main, so `adb install -r` never downgrades).
    KARTKA_BUILD="$(git -C "${ROOT}" rev-parse --short HEAD)"
    KARTKA_VERSION_CODE="$(git -C "${ROOT}" rev-list --count HEAD)"
    readonly KARTKA_BUILD KARTKA_VERSION_CODE
    DEFINES="$(dart_defines)"
    readonly DEFINES
    run_step "$step" "${@:3}"
    if [[ "$step" == apk ]]; then
        ls -l "${ROOT}/build/app/outputs/flutter-apk/app-${MODE}.apk"
    fi
}

main "$@"
