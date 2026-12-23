#!/bin/bash
# ============================================================================
# Offline test for check_all_manga.sh: adb is a stub on PATH that fakes a
# phone whose app "runs" the check when it is started. Touches no phone.
# Run: tools/phone/test_check_all_manga.sh
# ============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
readonly HERE
readonly SCRIPT="$HERE/check_all_manga.sh"
SANDBOX=""
FAILS=0

cleanup() {
    if [[ -n "$SANDBOX" && -d "$SANDBOX" ]]; then rm -rf "$SANDBOX"; fi
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*"
    FAILS=$((FAILS + 1))
}

# A stub adb over $STUB_DIR/files (the app's files dir). Starting the app
# answers the request: the lines of $STUB_DIR/lines, under the asked id.
# Every call is appended to $STUB_DIR/calls.
make_stub() {
    mkdir -p "$SANDBOX/bin" "$SANDBOX/files"
    cat >"$SANDBOX/bin/adb" <<'EOF'
#!/bin/bash
echo "$*" >>"$STUB_DIR/calls"
shift 2
readonly PHONE_FILES=/sdcard/Android/data/com.kuhy.kartka/files
local_path() { echo "$STUB_DIR/files${1#"$PHONE_FILES"}"; }
case "$1 ${2:-}" in
    "get-state ") echo "$STUB_STATE" ;;
    "shell mkdir") mkdir -p "$(local_path "$4")" ;;
    "shell chmod") chmod "$3" "$(local_path "$4")" ;;
    "shell settings") [[ "$3" == put ]] || echo 0 ;;
    "shell dumpsys")
        echo "  mCurrentFocus=Window{1 u0 x/.${STUB_TOP:-NexusLauncherActivity}}"
        ;;
    "shell pidof")
        # A closed app has no process until it is started once more.
        if [[ -z "${STUB_CLOSED:-}" || "$(grep -c monkey "$STUB_DIR/calls")" != 1 ]]; then echo 42; fi
        ;;
    "shell monkey")
        dir="$STUB_DIR/files/open-check"
        id="$(sed -E 's/.*"id": "([^"]*)".*/\1/' "$dir/request.json")"
        { echo "{\"id\":\"$id\",\"total\":2}"; cat "$STUB_DIR/lines"; } >"$dir/report.jsonl"
        ;;
    shell*) ;;
    pull*) cp "$(local_path "$2")" "$3" ;;
    push*) cp "$2" "$(local_path "$3")" ;;
    *) exit 2 ;;
esac
EOF
    chmod +x "$SANDBOX/bin/adb"
}

setup() {
    cleanup
    SANDBOX="$(mktemp -d)"
    make_stub
}

# Runs the script with the given options; output in $SANDBOX/log.
run_script() {
    PATH="$SANDBOX/bin:$PATH" STUB_DIR="$SANDBOX" STUB_STATE="${STATE:-device}" \
        KARTKA_CHECK_DEST="$SANDBOX/out" POLL_S=0.1 STALL_S=1 HOME_S=0 \
        "$SCRIPT" "$@" >"$SANDBOX/log" 2>&1
}

# $1 = the status the script must end with, the rest = its options.
expect_status() {
    local want="$1" got=0
    shift
    run_script "$@" || got=$?
    [[ "$got" == "$want" ]] || fail "$* ended with $got, not $want: $(cat "$SANDBOX/log")"
}

says() { grep -qF -- "$1" "$SANDBOX/log" || fail "no '$1' in: $(cat "$SANDBOX/log")"; }
asked() { grep -qF -- "$1" "$SANDBOX/files/open-check/request.json" || fail "no '$1' asked"; }

readonly OPENED='{"key":"s|a","title":"A","try":1,"standIn":true,"note":"This is chapter 2 from X."}'
readonly BROKEN='{"key":"s|b","title":"B","try":1,"stage":"pages","error":"HTTP 403 https://x.test/b","elsewhere":"MangaDex: no pages"}'

test_all_open() {
    setup
    printf '%s\n' "$OPENED" "$BROKEN" '{"key":"s|b","title":"B","try":2}' '{"done":true}' >"$SANDBOX/lines"
    expect_status 0
    says "2 of 2 manga open (1 from another source), 0 do not"
    says "A: This is chapter 2 from X."
    asked '"newest": false'
    [[ "$(stat -c %a "$SANDBOX/files/open-check")" == 2777 ]] || fail "the app cannot write there, or adb not read it"
    [[ "$(stat -c %a "$SANDBOX/files/open-check/request.json")" == 666 ]] || fail "the app cannot read it"
    grep -q 'settings put global stay_on_while_plugged_in 0' "$SANDBOX/calls" || fail "screen not restored"
}

test_failed_are_listed_and_asked_again() {
    setup
    printf '%s\n' "$OPENED" "$BROKEN" '{"done":true}' >"$SANDBOX/lines"
    expect_status 1 --newest
    says "1 x pages: HTTP 403"
    says "B  [s|b]"
    says "MangaDex: no pages"
    asked '"newest": true'
    expect_status 1 --failed
    asked '"keys": ["s|b"]'
}

test_nothing_failed_before() {
    setup
    mkdir -p "$SANDBOX/out"
    echo "$OPENED" >"$SANDBOX/out/report.jsonl"
    expect_status 2 --failed
    says "no failed manga"
}

test_a_stuck_app() {
    setup
    echo "$OPENED" >"$SANDBOX/lines"
    expect_status 2
    says "1 of 2 opened, 0 failed so far"
    says "--resume goes on"
    echo '{"done":true}' >>"$SANDBOX/lines"
    # One manga has no line: that is no pass.
    expect_status 1 --resume
}

starts() { [[ "$(grep -c monkey "$SANDBOX/calls")" == "$1" ]] || fail "not started $1 time(s)"; }

test_the_run_goes_on_off_screen() {
    setup
    echo "$OPENED" >"$SANDBOX/lines"
    expect_status 2
    asked '"offScreen": true'
    starts 1
    (($(grep -c 'deviceidle tempwhitelist -d 1800000 com.kuhy.kartka' "$SANDBOX/calls") > 1)) ||
        fail "the allow-list is not renewed"
}

test_a_closed_app_is_started_again() {
    setup
    echo "$OPENED" >"$SANDBOX/lines"
    STUB_CLOSED=1 expect_status 2
    says "the app was closed: started again"
    starts 2
    [[ "$(grep -c force-stop "$SANDBOX/calls")" == 1 ]] || fail "stopped twice"
    setup
    echo "$OPENED" >"$SANDBOX/lines"
    # Another app is in front: kuhy uses the phone.
    STUB_CLOSED=1 STUB_TOP=OtherActivity expect_status 2
    starts 1
}

test_no_device_and_bad_option() {
    setup
    STATE=offline expect_status 2
    says "not connected"
    expect_status 2 --nope
}

main() {
    test_all_open
    test_failed_are_listed_and_asked_again
    test_nothing_failed_before
    test_a_stuck_app
    test_the_run_goes_on_off_screen
    test_a_closed_app_is_started_again
    test_no_device_and_bad_option
    if ((FAILS > 0)); then
        echo "$FAILS check(s) failed"
        exit 1
    fi
    echo "check_all_manga: all checks passed"
}

main "$@"
