#!/bin/bash
# ============================================================================
# Opens EVERY manga of the library on the phone and lists the ones that fail.
#
# The app does it itself, with the reader's own code (lib/open_check/): the
# chapter Continue would open, its page list, its first image, also through
# a stand-in source when the site blocks the phone. This script leaves the
# request in the app's files dir, starts the app, and reads the report.
# About 25 min for 700 manga (MangaDex allows 40 page lists a minute). It
# restarts the app and keeps the screen on; reading marks do not change.
# The phone stays free for other apps: Android cuts the network of an app off
# screen and freezes it, so the app is put on the phone's temporary allow-list,
# renewed at every look, which runs out by itself after ALLOW_MS. Should
# Android still close the app, it is started again once the phone sat on its
# home screen for HOME_S; another app in front is let be.
# A run cut off (cable, reboot) goes on when the app starts: use --resume.
#
# Usage: tools/phone/check_all_manga.sh [--newest] [--failed | --resume]
#   --newest  each manga's last chapter instead of its Continue one
#   --failed  only the manga that failed in the last report
#   --resume  watch the run already asked for
# Env: ADB_SERIAL (default 23181JEGR08034), KARTKA_CHECK_DEST (reports, default
#      ~/data/claude-scratch/kartka-open-check), POLL_S (default 15),
#      STALL_S (no new line for this long = the app is stuck, default 300),
#      HOME_S (default 45)
# Exit: 0 every manga opened, 1 some did not, 2 the check could not run.
# ============================================================================

set -euo pipefail

readonly ADB_SERIAL="${ADB_SERIAL:-23181JEGR08034}"
readonly DEST="${KARTKA_CHECK_DEST:-$HOME/data/claude-scratch/kartka-open-check}"
readonly POLL_S="${POLL_S:-15}"
readonly STALL_S="${STALL_S:-300}"
readonly HOME_S="${HOME_S:-45}"
readonly ALLOW_MS=1800000
readonly APP=com.kuhy.kartka
readonly REMOTE="/sdcard/Android/data/$APP/files/open-check"
readonly REPORT="$DEST/report.jsonl"
HERE="$(cd "$(dirname "$0")" && pwd)"
readonly HERE
STAY_ON=""
HOME_SINCE=""

die() {
    echo "check_all_manga: $*" >&2
    exit 2
}

phone() { adb -s "$ADB_SERIAL" "$@"; }

restore_screen() {
    if [[ -n "$STAY_ON" ]]; then
        phone shell settings put global stay_on_while_plugged_in "$STAY_ON" || true
    fi
}

# Copies the report here; false while there is none.
fetch_report() {
    phone pull "$REMOTE/report.jsonl" "$REPORT.part" >/dev/null 2>&1 || return 1
    mv "$REPORT.part" "$REPORT"
}

start_app() {
    STAY_ON="$(phone shell settings get global stay_on_while_plugged_in | tr -d '\r')"
    [[ "$STAY_ON" =~ ^[0-9]+$ ]] || STAY_ON=0
    trap restore_screen EXIT
    phone shell svc power stayon usb
    phone shell input keyevent KEYCODE_WAKEUP
    phone shell am force-stop "$APP"
    show_app || die "the app did not start"
    allow_off_screen || die "the phone did not allow the app its network off screen"
}

show_app() {
    phone shell monkey -p "$APP" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
}

# Leaves the app its network and its processor time while it is off screen.
allow_off_screen() {
    phone shell cmd deviceidle tempwhitelist -d "$ALLOW_MS" "$APP" >/dev/null
}

# Starts a closed app again once the phone sat on its home screen for HOME_S.
keep_running() {
    local top
    if [[ -n "$(phone shell pidof "$APP" || true)" ]]; then
        HOME_SINCE=""
        return
    fi
    top="$(phone shell dumpsys window | grep mCurrentFocus || true)"
    if [[ "$top" != *auncher* ]]; then
        HOME_SINCE=""
        return
    fi
    HOME_SINCE="${HOME_SINCE:-$SECONDS}"
    if ((SECONDS - HOME_SINCE >= HOME_S)); then
        echo "the app was closed: started again"
        show_app || true
        HOME_SINCE=""
    fi
}

# Waits until the report of run $1 is complete, saying how far it is.
watch_run() {
    local id="$1" seen=-1 now last=$SECONDS
    while true; do
        now=0
        if fetch_report && { [[ -z "$id" ]] || grep -q "\"id\":\"$id\"" "$REPORT"; }; then
            now="$(wc -l <"$REPORT")"
            if grep -q '"done":true' <<<"$(tail -n 1 "$REPORT")"; then return 0; fi
        fi
        if ((now != seen)); then
            seen=$now
            last=$SECONDS
            python3 "$HERE/open_check_summary.py" --progress "$REPORT" "$now"
        elif ((SECONDS - last > STALL_S)); then
            die "no news for ${STALL_S}s (the app was closed?); --resume goes on"
        fi
        allow_off_screen || true
        keep_running
        sleep "$POLL_S"
    done
}

main() {
    local newest=false failed=false resume=false arg
    for arg in "$@"; do
        case "$arg" in
        --newest) newest=true ;;
        --failed) failed=true ;;
        --resume) resume=true ;;
        *) die "unknown option $arg" ;;
        esac
    done
    [[ "$(phone get-state 2>/dev/null || true)" == device ]] ||
        die "device $ADB_SERIAL not connected (adb devices)"
    mkdir -p "$DEST"
    local id=""
    if ! $resume; then
        id="$(date -u +%Y%m%dT%H%M%SZ)"
        local keep=()
        if $failed; then keep=(--failed "$REPORT"); fi
        python3 "$HERE/open_check_summary.py" --request "$id" "$newest" "${keep[@]}" \
            >"$DEST/request.json" || die "no failed manga to check again"
        phone shell mkdir -p "$REMOTE"
        phone push "$DEST/request.json" "$REMOTE/request.json" >/dev/null || die "adb push failed"
        # What adb makes there is closed to the app; the set group lets adb read
        # what the app writes back. The app only reads the request, and deletes it
        # through the directory.
        phone shell chmod 2777 "$REMOTE" || die "chmod failed"
        phone shell chmod 644 "$REMOTE/request.json" || die "chmod failed"
    fi
    start_app
    watch_run "$id"
    cp "$REPORT" "$DEST/report-$(date -u +%Y%m%dT%H%M%SZ).jsonl"
    python3 "$HERE/open_check_summary.py" "$REPORT"
}

main "$@"
