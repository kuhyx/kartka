#!/bin/bash

# ============================================================================
# test_build_web.sh -- when ./run.sh builds the web bundle and when it reuses
# the one in build/web (scripts/build_web.sh fresh).
#
# Everything is fake and lives in one temp dir: a git repo with the real
# run.sh and build_web.sh, a HOME of its own (the OAuth file) and a fake fvm
# first on PATH that counts its `flutter build web` calls. No Flutter runs.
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
        echo build >> "$FAKE/builds"
        rm -rf build/web && mkdir -p build/web
        printf '<html>\n<head>\n</head>\n</html>\n' > build/web/index.html
        cp lib/main.dart build/web/main.dart.js
        ;;
    *) echo "fake fvm: unexpected: $*" >&2; exit 1 ;;
esac
EOF
    chmod +x "${FAKE}/bin/fvm"
    export PATH="${FAKE}/bin:${PATH}"
    cp "${HERE}/../run.sh" "${REPO}/run.sh"
    cp "${HERE}/build_web.sh" "${REPO}/scripts/build_web.sh"
    printf 'name: kartka\nversion: 0.1.0+1\n' > "${REPO}/pubspec.yaml"
    printf 'build/\n' > "${REPO}/.gitignore"
    printf 'void main() {}\n' > "${REPO}/lib/main.dart"
    printf 'wrapper\n' > "${REPO}/desktop/README.md"
    git init -q "${REPO}"
    g add -A
    g commit -qm init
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

    KARTKA_BUILD="$(g rev-parse --short HEAD)" "${REPO}/scripts/build_web.sh" compile > /dev/null
    if [[ "$(builds)" == 12 ]]; then pass "pub/compile (deploy.sh) always build"; else fail "compile did not build"; fi
    expect 12 "the launcher reuses the build deploy.sh made"

    g commit -q --allow-empty -m "one more"
    touch "${FAKE}/fail"
    if "${REPO}/run.sh" > /dev/null 2>&1; then fail "a failed build must fail run.sh"; else pass "a failed build fails run.sh"; fi
    rm "${FAKE}/fail"
    expect 13 "the start after a failed build builds"

    rm "${REPO}/build/web/main.dart.js"
    expect 14 "a bundle with no main.dart.js is built again"

    echo
    if [[ "${FAILS}" -gt 0 ]]; then echo "${FAILS} case(s) failed"; exit 1; fi
    echo "all cases passed"
}

main "$@"
