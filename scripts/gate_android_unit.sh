#!/bin/bash

# ============================================================================
# Gate step: the Kotlin unit tests (rate limiter's admission rules, one call
# in flight per manga, what a Cloudflare answer means): every *Test.kt under
# android/app/src/test, each with the class it is named after. They run on
# the JVM: no device, no Android runtime. Capped like test_shard.sh when run
# from an agent session.
#
# Compiled and run without Gradle, whose configuration alone takes 53 s on a
# loaded PC (cap: 60 s). Two capped calls, `compile` (20-40 s, skipped while
# its input is the one compiled last) and `run` (5 s). The jars are the ones
# Gradle fetched for the app build, in the versions android/ names. When one
# is missing (new machine, new version), Gradle runs the tests and fetches it.
#
# Usage: scripts/gate_android_unit.sh [compile|run]   (a step: already capped)
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly CAPPED="${HOME}/.claude/scripts/capped.sh"
readonly SRC=android/app/src
readonly OUT=build/kotlin_unit
readonly JARS="${GRADLE_USER_HOME:-${HOME}/.gradle}/caches/modules-2/files-2.1"
readonly JVM=(-XX:TieredStopAtLevel=1 -XX:+UseSerialGC -Xmx1G)

# version_of <file> <text before the version>
version_of() { sed -n "s/.*$2\([0-9.]*\)\".*/\1/p" "$1" | head -1; }

# jar <group> <artifact> <version, empty = the newest> [aar]
jar() {
    local file
    file="$(find "${JARS}/$1/$2/${3:-}" -name "*.${4:-jar}" ! -name '*-sources.jar' 2>/dev/null | sort -V | tail -1)"
    [[ -n "${file}" ]] || return 1
    echo "${file}"
}

# paths <jar>...: joined with ':'
paths() { local IFS=:; echo "$*"; }

# Sets the compiler's and the tests' classpath; 3 = a jar is missing.
find_jars() {
    local kotlin okhttp coroutines junit stdlib core android
    kotlin="$(version_of android/settings.gradle.kts 'kotlin.android") version "')"
    okhttp="$(version_of android/app/build.gradle.kts 'okhttp3:okhttp:')"
    coroutines="$(version_of android/app/build.gradle.kts 'kotlinx-coroutines-android:')"
    junit="$(version_of android/app/build.gradle.kts 'junit:junit:')"
    # The platform with the SDK's own stub classes: others here have the
    # real ones, which call into Android.
    android="$(sed -n 's/^sdk.dir=//p' android/local.properties)/platforms/android-37.0/android.jar"

    local kt=org.jetbrains.kotlin
    stdlib="$(jar $kt kotlin-stdlib "${kotlin}")" || return 3
    core="$(jar org.jetbrains.kotlinx kotlinx-coroutines-core-jvm "${coroutines}")" || return 3
    aar="$(jar com.squareup.okhttp3 okhttp-android "${okhttp}" aar)" || return 3
    compiler_jar="$(jar $kt kotlin-compiler-embeddable "${kotlin}")" || return 3
    compiler="$(paths "${compiler_jar}" "${stdlib}" "${core}" \
        "$(jar $kt kotlin-script-runtime "${kotlin}")" \
        "$(jar $kt kotlin-daemon-embeddable "${kotlin}")" \
        "$(jar $kt kotlin-reflect '')" "$(jar org.jetbrains annotations '')")"
    classpath="$(paths "${stdlib}" "${core}" "${OUT}/classes.jar" \
        "$(jar com.squareup.okio okio-jvm '')" "$(jar junit junit "${junit}")" \
        "$(jar org.hamcrest hamcrest-core '')" "${android}")"
    # An empty entry is a jar that was not found.
    [[ ":${compiler}:${classpath}:" != *::* && -e "${android}" ]] || return 3
}

find_tests() {
    local test main class
    while IFS= read -r test; do
        main="${test/src\/test/src\/main}"
        sources+=("${test}" "${main%Test.kt}.kt")
        class="${test#"${SRC}/test/kotlin/"}"
        class="${class%.kt}"
        classes+=("${class//\//.}")
    done < <(find "${SRC}/test" -name '*Test.kt' | sort)
    ((${#classes[@]})) || { echo "gate_android_unit: no tests found" >&2; return 1; }
}

compile() {
    local input
    input="$({ cat "${sources[@]}"; echo "${sources[*]} ${compiler} ${classpath}"; } | sha256sum)"
    [[ "$(cat "${OUT}/input" 2>/dev/null)" != "${input}" ]] || return 0
    rm -rf "${OUT}"
    mkdir -p "${OUT}/out"
    unzip -qo "${aar}" classes.jar -d "${OUT}"
    # In one go: class by class, at the capped job's idle disk priority, the
    # compiler took over 50 s to load on a loaded PC.
    cat "${compiler_jar}" >/dev/null
    java "${JVM[@]}" -cp "${compiler}" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
        -no-stdlib -no-reflect -nowarn -jvm-target 17 -cp "${classpath}" \
        -d "${OUT}/out" "${sources[@]}" || return 1
    echo "${input}" >"${OUT}/input"
}

run() {
    java "${JVM[@]}" -cp "${OUT}/out:${classpath}" org.junit.runner.JUnitCore "${classes[@]}" || return 1
}

main() {
    export CAP_MEM="${CAP_MEM:-4G}" CAP_CPU_PCT="${CAP_CPU_PCT:-20}"
    local -a pre=()
    if [[ -x "${CAPPED}" && -z "${CI:-}" ]]; then pre=("${CAPPED}"); fi
    if (($#)); then
        local aar compiler_jar compiler classpath
        local -a sources=() classes=()
        find_jars
        find_tests
        "$1"
        return
    fi
    local step status
    for step in compile run; do
        status=0
        "${pre[@]}" "$0" "${step}" || status=$?
        ((status != 3)) || break
        ((status == 0)) || exit "${status}"
    done
    ((status == 3)) || exit 0
    echo "gate_android_unit: a jar is missing, Gradle runs the tests"
    "${pre[@]}" scripts/build_android.sh profile gradle :app:testDebugUnitTest
}

main "$@"
