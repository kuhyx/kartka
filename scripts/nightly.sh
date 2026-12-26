#!/bin/bash
# The nightly checks on kuhy's PC (todoImplementer nightly.py). Every check runs,
# also after a red one; the red ones are named at the end.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

red=()
check() { # check <name> <command...>; exit 75 means the build queue is busy
    local name=$1 rc
    shift
    echo "== $name"
    while :; do
        rc=0
        "$@" || rc=$?
        ((rc == 75)) || break
    done
    ((rc == 0)) || red+=("$name")
}

check format fvm dart format --output=none --set-exit-if-changed lib test desktop
# The shards one after the other: the night gives a step 4 GiB, and one run of the whole suite needs more.
check tests env TEST_ALL_FORCE=1 scripts/test_all.sh
check desktop bash -c 'cd desktop && fvm dart pub get && fvm dart test --reporter=compact -j 4'

if ((${#red[@]})); then
    echo "nightly: red: ${red[*]}" >&2
    exit 1
fi
echo "nightly: all green"
