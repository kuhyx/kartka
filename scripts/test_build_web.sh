#!/bin/bash

# ============================================================================
# test_build_web.sh -- when ./run.sh builds the web bundle and when it reuses
# the one in build/web (scripts/build_web.sh fresh).
#
# Everything is fake and lives in one temp dir: a git repo with the real
# run.sh and build_web.sh, a HOME of its own (the OAuth file) and a fake fvm
# first on PATH that counts its `flutter build web` calls. No Flutter runs.
# The steps deploy.sh runs (scripts/lib/build_web_split.sh) get a fake dart,
# which writes down its calls and makes the files each stage would.
#
#   scripts/test_build_web.sh        exit 0 when every case passes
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
fail() { printf 'FAIL %s\n' "$1"; FAILS=$((FAILS + 1)); }
g() { git -C "${REPO}" -c user.name=t -c user.email=t@t "$@"; }
builds() { wc -l < "${FAKE}/builds"; }
stamp() { sed -n 's/.*name="kartka-build" content="\([^"]*\)".*/\1/p' "${REPO}/build/web/index.html"; }

# expect <builds so far> <what>: one launcher start, then the build count.
expect() {
    "${REPO}/run.sh" > "${TMP}/out" 2>&1 || { fail "$2 (run.sh failed: $(tail -n 1 "${TMP}/out"))"; return; }
    if [[ "$(builds)" == "$1" && "$(stamp)" == "$(g rev-parse --short HEAD)" ]]; then
        pass "$2"
    else
        fail "$2 (builds $(builds), want $1; stamp '$(stamp)')"
    fi
}

setup() {
    mkdir -p "${FAKE}/bin" "${HOME}/.config/kartka" "${REPO}/scripts" "${REPO}/lib" "${REPO}/desktop"
    : > "${FAKE}/builds"
    cat > "${FAKE}/bin/fvm" <<'EOF'
#!/bin/bash
set -euo pipefail
case "$1 $2" in
    "install --skip-pub-get" | "dart pub" | "dart run") exit 0 ;;
    "flutter build")
        [[ ! -e "$FAKE/fail" ]] || { echo "fake fvm: the build fails" >&2; exit 1; }
        [[ "$*" != *--target=* ]] || exec "$FAKE/bin/fake_shell" "$@"
        echo build >> "$FAKE/builds"
        rm -rf build/web && mkdir -p build/web
        printf '<html>\n<head>\n</head>\n</html>\n' > build/web/index.html
        cp lib/main.dart build/web/main.dart.js
        ;;
    *) echo "fake fvm: unexpected: $*" >&2; exit 1 ;;
esac
EOF
    # The page around an empty app, and Flutter's words on how it calls dart2js.
    cat > "${FAKE}/bin/fake_shell" <<'EOF'
#!/bin/bash
set -euo pipefail
for a in "$@"; do case "$a" in --target=*) target="${a#*=}" ;; --output=*) out="${a#*=}" ;; esac; done
dir="$PWD/.dart_tool/flutter_build/abc"
mkdir -p "$out"
printf '<html>\n<head>\n</head>\n</html>\n' > "$out/index.html"
echo "empty app" > "$out/main.dart.js"
[[ ! -d "$dir" ]] || exit 0  # nothing changed: Flutter compiles nothing
mkdir -p "$dir"
echo "registrant" > "$dir/web_plugin_registrant.dart"
printf "import 'file://%s' as entrypoint;\n" "$target" > "$dir/main.dart"
call="$FAKE/bin/dart compile js -DFLUTTER_X=1 -O4"
echo "[ +1 ms] executing: $call -o $dir/app.dill --packages=p --cfe-only $dir/main.dart"
echo "[ +9 ms] executing: $call --minify -o $dir/main.dart.js $dir/app.dill"
EOF
    cat > "${FAKE}/bin/dart" <<'EOF'
#!/bin/bash
set -euo pipefail
echo "$*" >> "$FAKE/dart.calls"
[[ ! -e "$FAKE/dart_fail" ]] || exit 1
stage=""
while [[ $# -gt 0 ]]; do case "$1" in -o) out="$2"; shift ;; --stage=*) stage="${1#*=}" ;; esac; shift; done
case "$stage" in
    "") cat lib/main.dart > "$out" ;;
    closed-world) echo w > "${out}world.data" ;;
    global-inference) echo g > "${out}global.data" ;;
    codegen-emit-js) cat "${out%/*}"/{world,global}.data > /dev/null; echo "real app" > "$out" ;;
esac
EOF
    chmod +x "${FAKE}"/bin/*
    export PATH="${FAKE}/bin:${PATH}"
    cp "${HERE}/../run.sh" "${REPO}/run.sh"
    cp "${HERE}/build_web.sh" "${REPO}/scripts/build_web.sh"
    cp -R "${HERE}/lib" "${REPO}/scripts/lib"
    printf 'name: kartka\nversion: 0.1.0+1\n' > "${REPO}/pubspec.yaml"
    printf 'build/\n.dart_tool/\n' > "${REPO}/.gitignore"
    printf 'void main() {}\n' > "${REPO}/lib/main.dart"
    printf 'wrapper\n' > "${REPO}/desktop/README.md"
    git init -q "${REPO}"
    g add -A
    g commit -qm init
}

web() { KARTKA_BUILD="$(g rev-parse --short HEAD)" "${REPO}/scripts/build_web.sh" "$@" >> "${TMP}/out" 2>&1; }
page() { cat "${REPO}/build/web/main.dart.js" 2> /dev/null; }
# check <what> <condition>: the condition is eval'd here.
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

# The steps of deploy.sh, on a new commit after a launcher's build.
# shellcheck disable=SC2016,SC2034  # check evals its condition
split_cases() {
    local step old
    printf '{"ID":"a b"}' > "${HOME}/.config/kartka/oauth.json"
    g commit -q --allow-empty -m "split"
    old="$(page)"
    check "the steps are known by name" '[[ "$("${REPO}/scripts/build_web.sh" steps)" == "shell kernel world types js finish" ]]'
    check "an unknown step fails" '! web compile'
    check "a stage before its input fails" '! web world'
    for step in shell kernel world types js; do web "${step}" || fail "step ${step}"; done
    check "the old page is whole until the last step" '[[ "$(page)" == "${old}" && -s "${REPO}/build/web/index.html" ]]'
    web finish || fail "step finish"
    check "the page has the real app, stamped" '[[ "$(page)" == "real app" && "$(stamp)" == "$(g rev-parse --short HEAD)" ]]'
    check "four dart2js calls, each with the build's name" '[[ "$(grep -c -- "-DKARTKA_BUILD=$(stamp) " "${FAKE}/dart.calls")" == 4 ]]'
    check "and Flutter's defines and the OAuth ids" '[[ "$(grep -c -- "-DFLUTTER_X=1 .*-DID=a b" "${FAKE}/dart.calls")" == 4 ]]'
    check "the kernel is of the real main.dart" 'grep -q "package:kartka/main.dart" "${REPO}/build/web_split/main.dart"'
    expect 13 "the launcher reuses the build deploy.sh made"
    : > "${FAKE}/dart.calls"
    web kernel
    check "a build that is there already is not made again" '[[ ! -s "${FAKE}/dart.calls" ]]'

    g commit -q --allow-empty -m "split again"
    check "a stage of another commit's kernel fails" '! web world'
    for step in shell kernel; do web "${step}" || fail "step ${step} with Flutter's cache"; done
    touch "${FAKE}/dart_fail"
    check "a failed dart2js fails the step" '! web world'
    rm "${FAKE}/dart_fail"
    check "and the next steps" '! web types && ! web finish'
    check "the old page still works" '[[ "$(page)" == "real app" ]]'
}

main() {
    setup
    expect 1 "the first start builds"
    expect 1 "the next start reuses the build"

    printf 'more\n' >> "${REPO}/desktop/README.md"
    g commit -qam "a new commit"
    expect 2 "a new commit builds (the stamp names the commit)"
    expect 2 "and is reused after"

    printf '// edit\n' >> "${REPO}/lib/main.dart"
    expect 3 "an uncommitted lib/ edit builds"
    expect 4 "and builds on each start while it is uncommitted"
    g checkout -q -- lib
    expect 5 "the edit dropped: the build made from it is not reused"
    expect 5 "the clean build is reused"

    printf 'void extra() {}\n' > "${REPO}/lib/extra.dart"
    expect 6 "a new untracked lib/ file builds"
    rm "${REPO}/lib/extra.dart"
    expect 7 "the file gone: builds once more"

    printf '{"A":"1"}' > "${HOME}/.config/kartka/oauth.json"
    expect 8 "a new OAuth file builds"
    expect 8 "and is reused after"
    printf '{"A":"2"}' > "${HOME}/.config/kartka/oauth.json"
    expect 9 "a changed OAuth file builds"
    rm "${HOME}/.config/kartka/oauth.json"
    expect 10 "the OAuth file gone builds"

    sed -i '/kartka-build/d' "${REPO}/build/web/index.html"
    expect 11 "a bundle with no stamp (a bare flutter build) is built again"

    g commit -q --allow-empty -m "one more"
    touch "${FAKE}/fail"
    if "${REPO}/run.sh" > /dev/null 2>&1; then fail "a failed build must fail run.sh"; else pass "a failed build fails run.sh"; fi
    rm "${FAKE}/fail"
    expect 12 "the start after a failed build builds"

    rm "${REPO}/build/web/main.dart.js"
    expect 13 "a bundle with no main.dart.js is built again"

    split_cases

    echo
    if [[ "${FAILS}" -gt 0 ]]; then echo "${FAILS} case(s) failed"; exit 1; fi
    echo "all cases passed"
}

main "$@"
