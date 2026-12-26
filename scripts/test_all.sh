#!/bin/bash

# ============================================================================
# Run the whole flutter suite in under 60 s wall: one `flutter test`, 45 s warm
# and 53 s in a cold tree (measured 2026-12-23).
#
# The board's build wrapper makes it that fast. `# buildlock: one-compile` in
# dart_test.yaml asks it to compile all test files at once and to run them as
# four flutter runs side by side. Without the wrapper the call works the same,
# at flutter's own speed (~2 min). The shards of scripts/test_shards.txt take
# 121 s three at a time, as each compiles on its own; name them to run some.
#
# Inside capped.sh (60 s wall, 2-4 GiB, 10-20 % CPU) the whole suite cannot fit
# one call (about 460 CPU-s in all), so with no shard id it is resumable: each
# call runs the next one or two shards (~25 s each), saves a cursor in
# build/test_all.cursor and exits 0 while green; the call that finishes the last
# shard prints "suite complete". Name shards (`... s1 s2`) to run just those,
# TEST_ALL_FORCE=1 to run all of them in one call.
#
# Usage: scripts/test_all.sh [shard-id...]   (default: the whole suite)
# Output: flutter's own; with shards one line each (time, result), and a failing
# shard's log follows.
# ============================================================================

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT
readonly MANIFEST="${ROOT}/scripts/test_shards.txt"

# Memory ceiling of this cgroup in GiB (0 = none). One shard peaks near 1.9 GiB
# at -j 2 and the flutter tool alone reaches 1.3 GiB, so a capped scope
# (capped.sh: 4 GiB) runs one narrow shard at a time instead of an OOM kill
# (seen 2026-12-09: parallel shards under capped.sh died after 2 s).
cgroup_mem_gib() {
    local rel max
    rel="$(sed -n 's/^0:://p' /proc/self/cgroup 2>/dev/null)" || return 0
    max="$(cat "/sys/fs/cgroup${rel}/memory.max" 2>/dev/null)" || max=max
    [[ "${max}" =~ ^[0-9]+$ ]] && echo $((max / 1024 ** 3)) || echo 0
}
MEM_GIB="$(cgroup_mem_gib)"
if ((MEM_GIB > 0 && MEM_GIB < 12)); then
    PARALLEL="${TEST_ALL_PARALLEL:-$((MEM_GIB / 4 > 0 ? MEM_GIB / 4 : 1))}"
    JOBS="${TEST_ALL_JOBS:-2}"
else
    PARALLEL="${TEST_ALL_PARALLEL:-3}"
    JOBS="${TEST_ALL_JOBS:-4}"
fi
readonly PARALLEL JOBS

# One shard: log to $2, write "<rc> <secs>" to $2.rc.
run_shard() {
    local id="$1" log="$2" line start rc
    local -a paths
    line="$(sed -e 's/#.*//' "${MANIFEST}" | awk -v id="${id}" '$1 == id')"
    [[ -n "${line}" ]] || { echo "unknown shard '${id}'" >"${log}"; echo "2 0" >"${log}.rc"; return; }
    read -ra paths <<<"${line#"${id}"}"
    start=${SECONDS}
    while :; do # exit 75 means the build queue is busy
        rc=0
        (cd "${ROOT}" && fvm flutter test --no-pub -j "${JOBS}" --reporter=compact "${paths[@]}") >"${log}" 2>&1 || rc=$?
        ((rc == 75)) || break
    done
    echo "${rc} $((SECONDS - start))" >"${log}.rc"
}

# report_shard ID LOGDIR: print the shard's line (and a failing shard's log); return its rc.
report_shard() {
    local id="$1" dir="$2" rc secs
    read -r rc secs <"${dir}/${id}.log.rc"
    printf '%s: %s in %s s | %s\n' "${id}" "$([[ ${rc} -eq 0 ]] && echo ok || echo FAILED)" "${secs}" \
        "$(tr '\r' '\n' <"${dir}/${id}.log" | grep -E 'All tests passed|Some tests failed|^[0-9:]+ \+[0-9]+' | tail -1 | cut -c1-100)"
    if [[ ${rc} -ne 0 ]]; then
        tr '\r' '\n' <"${dir}/${id}.log" | grep -v -E '^[0-9:]+ \+[0-9]+.*: ' | tail -60
    fi
    return "${rc}"
}

# resume DIR ID...: the capped-scope run. A 60 s call cannot hold the whole
# suite, so run the shards after the saved cursor one at a time while a next
# shard still fits (it takes up to ~30 s), save the cursor after each green
# shard, and say how far the suite got. The cursor belongs to one tree state
# (HEAD plus the diff), so a changed tree starts over. Run it again to go on.
resume() {
    local dir="$1"
    shift
    local -a all=("$@")
    local cursor="${ROOT}/build/test_all.cursor" key next=0 id first=1
    key="$(git -C "${ROOT}" rev-parse HEAD)-$(git -C "${ROOT}" diff HEAD | sha1sum | cut -c1-12)"
    if [[ -f "${cursor}" ]] && [[ "$(sed -n 1p "${cursor}")" == "${key}" ]]; then
        next="$(sed -n 2p "${cursor}")"
    fi
    ((next < ${#all[@]})) || next=0
    mkdir -p "${ROOT}/build"
    while ((next < ${#all[@]})); do
        ((first || SECONDS < ${RESUME_BUDGET:-25})) || break
        first=0
        id="${all[next]}"
        run_shard "${id}" "${dir}/${id}.log"
        report_shard "${id}" "${dir}" || { echo "test_all: RED at ${id} (cursor stays on it)"; exit 1; }
        next=$((next + 1))
        printf '%s\n%s\n' "${key}" "${next}" >"${cursor}"
    done
    if ((next >= ${#all[@]})); then
        rm -f "${cursor}"
        echo "test_all: suite complete, all ${#all[@]} shards green (${SECONDS} s in this call)"
    else
        echo "test_all: green so far, ${next} of ${#all[@]} shards (${SECONDS} s in this call); run it again to go on"
    fi
    exit 0
}

main() {
    cd "${ROOT}"
    "${ROOT}/scripts/check_test_shards.sh" >/dev/null
    local -a ids=("$@")
    if [[ ${#ids[@]} -eq 0 ]] && ((MEM_GIB == 0 || MEM_GIB >= 12)); then
        exec python3 "${ROOT}/scripts/test_receipts.py" fvm flutter test --reporter=compact
    fi
    local resumable=0
    if [[ ${#ids[@]} -eq 0 && ${MEM_GIB} -gt 0 && ${MEM_GIB} -lt 12 && -z "${TEST_ALL_FORCE:-}" ]]; then
        resumable=1
    fi
    if [[ ${#ids[@]} -eq 0 ]]; then
        mapfile -t ids < <("${ROOT}/scripts/check_test_shards.sh" --list)
    fi
    local dir
    dir="$(mktemp -d)"
    trap 'rm -rf "${dir}"' EXIT
    ((resumable)) && resume "${dir}" "${ids[@]}"
    local running=0 id
    for id in "${ids[@]}"; do
        if ((running >= PARALLEL)); then wait -n || true; running=$((running - 1)); fi
        run_shard "${id}" "${dir}/${id}.log" &
        running=$((running + 1))
    done
    wait
    local failed=0
    for id in "${ids[@]}"; do
        report_shard "${id}" "${dir}" || failed=1
    done
    echo "test_all: ${#ids[@]} shards in ${SECONDS} s, $([[ ${failed} -eq 0 ]] && echo green || echo RED)"
    exit "${failed}"
}

main "$@"
