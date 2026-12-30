#!/bin/bash

# ============================================================================
# test_build_android.sh -- what scripts/build_android.sh runs before its
# Gradle or Dart step: `flutter build apk --config-only` only when the project
# changed, and no flutter run at all just to name the SDK. Each step of a
# deploy has 60 s, so anything run for nothing gets it killed.
#
# Everything is fake and lives in one temp dir: a git repo with the real
# build_android.sh, a HOME of its own, an SDK holding only its version file, a
# gradlew that writes down its arguments and a fake fvm first on PATH. Like
# flutter, the fake config-only leaves local.properties alone when it exists.
#
#   scripts/test_build_android.sh     exit 0 when every case passes
# ============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
readonly HERE TMP
trap 'rm -rf "${TMP}"' EXIT
readonly REPO="${TMP}/repo" FAKE="${TMP}/fake"
export FAKE HOME="${TMP}/home"
FAILS=0

pass() { printf 'ok   %s\n' "$1"; }
fail() {
    printf 'FAIL %s\n' "$1"
    FAILS=$((FAILS + 1))
}

setup() {
    mkdir -p "${FAKE}/bin" "${FAKE}/sdk/bin/cache" "${FAKE}/ndk" "${HOME}" \
        "${REPO}/scripts/lib" "${REPO}/android/app" "${REPO}/.dart_tool"
    cp "${HERE}/build_android.sh" "${REPO}/scripts/"
    cp "${HERE}/lib/signing.sh" "${REPO}/scripts/lib/"
    cp "${HERE}/../android/app/build.gradle.kts" "${REPO}/android/app/"
    printf 'name: kartka\nversion: 0.1.0+1\n' > "${REPO}/pubspec.yaml"
    : > "${REPO}/pubspec.lock"
    : > "${REPO}/.fvmrc"
    : > "${FAKE}/calls"
    printf '{"frameworkVersion":"9.8.7","channel":"stable","repositoryUrl":"u",%s}\n' \
        '"frameworkRevision":"abc","engineRevision":"def","dartSdkVersion":"3.0"' \
        > "${FAKE}/sdk/bin/cache/flutter.version.json"
    cat > "${FAKE}/bin/fvm" <<'FVM'
#!/bin/bash
set -euo pipefail
echo "$*" >> "${FAKE}/calls"
if [[ "$*" == "flutter --quiet assemble "* ]]; then
    printf '%s\n' "${!#}" > "${FAKE}/target"
    exit 0
fi
[[ "$*" == "flutter build apk --config-only" ]] || exit 1
[[ ! -f "${FAKE}/queued" ]] || exit 75
[[ -f android/local.properties ]] ||
    printf 'flutter.sdk=%s/sdk\nsdk.dir=%s\n' "${FAKE}" "${FAKE}" > android/local.properties
: > .dart_tool/package_config.json
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/gradle"\n' "${FAKE}" > android/gradlew
chmod +x android/gradlew
FVM
    chmod +x "${FAKE}/bin/fvm"
    export PATH="${FAKE}/bin:${PATH}"
    local kt="${FAKE}/sdk/packages/flutter_tools/gradle/src/main/kotlin"
    mkdir -p "${kt}"
    echo 'val minSdkVersion: Int = 24' > "${kt}/FlutterExtension.kt"
    git -C "${REPO}" init -q
    git -C "${REPO}" add pubspec.yaml
    git -C "${REPO}" -c user.name=t -c user.email=t@t commit -qm init
}

# run_build: one `gradle` step, which only needs the config and the defines.
run_build() { "${REPO}/scripts/build_android.sh" release gradle help > "${TMP}/out" 2>&1; }

# expect <fvm calls so far> <what>
expect() {
    run_build || { fail "$2 (failed: $(tail -n 1 "${TMP}/out"))"; return; }
    local calls
    calls="$(wc -l < "${FAKE}/calls")"
    if [[ "${calls}" == "$1" ]]; then pass "$2"; else fail "$2 (fvm calls ${calls}, want $1)"; fi
}

# age <file>: newer than local.properties, as after a pull that wrote it.
age() {
    touch -d '2 hours ago' "${REPO}/android/local.properties"
    touch -d '1 hour ago' "${REPO}/pubspec.yaml" "${REPO}/pubspec.lock" "${REPO}/.fvmrc"
    touch -d '1 minute ago' "${REPO}/$1"
}

main() {
    setup
    expect 1 "a cold tree runs config-only"
    expect 1 "a warm tree runs no flutter at all"
    local file calls=1
    for file in pubspec.yaml pubspec.lock .fvmrc; do
        age "${file}"
        calls=$((calls + 1))
        expect "${calls}" "a newer ${file} runs config-only"
        expect "${calls}" "... once, though flutter left local.properties alone"
    done

    local want
    want="$(printf 'FLUTTER_VERSION=9.8.7' | base64 -w0)"
    if grep -q -- "-Pdart-defines=.*${want}" "${FAKE}/gradle"; then
        pass "the SDK's version file fills the defines"
    else
        fail "the SDK's version file fills the defines"
    fi

    # The build queue's "not run yet" must reach the caller, and leave the
    # step to be run again.
    age pubspec.yaml
    : > "${FAKE}/queued"
    local rc=0
    run_build || rc=$?
    if [[ "${rc}" == 75 ]]; then pass "exit 75 passes through"; else fail "exit 75 passes through (got ${rc})"; fi
    rm "${FAKE}/queued"
    expect $((calls + 2)) "a queued config-only runs again"

    # A deploy runs `config` in a call of its own, so `kernel` has its 60 s alone.
    age pubspec.lock
    : > "${FAKE}/calls"
    rm -f "${FAKE}/gradle" "${FAKE}/target"
    "${REPO}/scripts/build_android.sh" release config > "${TMP}/out" 2>&1 || true
    if [[ "$(cat "${FAKE}/calls")" == "flutter build apk --config-only" && ! -e "${FAKE}/gradle" ]]; then
        pass "the config step runs config-only and nothing else"
    else
        fail "the config step runs config-only and nothing else"
    fi
    "${REPO}/scripts/build_android.sh" release kernel > "${TMP}/out" 2>&1 || true
    if [[ "$(grep -c 'config-only' "${FAKE}/calls")" == 1 && -e "${FAKE}/target" ]]; then
        pass "the kernel step after it runs the compile alone"
    else
        fail "the kernel step after it runs the compile alone"
    fi

    # Flutter names its cache folder after these arguments: with another minSdk
    # than Gradle's, `aot` finds nothing of `kernel` and compiles it all again.
    if grep -q -- '-dMinSdkVersion=28 ' "${FAKE}/calls"; then
        pass "the kernel step passes the app's minSdk, as Gradle does"
    else
        fail "the kernel step passes the app's minSdk, as Gradle does"
    fi

    # assemble lists only the bundle names; the bare AOT target is unknown.
    "${REPO}/scripts/build_android.sh" release snapshot > "${TMP}/out" 2>&1 || true
    if [[ "$(cat "${FAKE}/target" 2>/dev/null)" == android_aot_bundle_release_android-arm64 ]]; then
        pass "the snapshot step names a target assemble knows"
    else
        fail "the snapshot step names a target assemble knows"
    fi

    # Either one missing, and the version makes R8 run for every commit: 60 s.
    local app="${HERE}/../android/app/build.gradle.kts"
    if grep -q '^apply(from = rootProject.file("r8_inputs.gradle"))' "${app}" &&
        grep -q '^ *isShrinkResources = false' "${app}"; then
        pass "R8 does not depend on the version"
    else
        fail "R8 does not depend on the version"
    fi

    if ((FAILS)); then
        printf '%s case(s) failed\n' "${FAILS}"
        exit 1
    fi
}

main "$@"
