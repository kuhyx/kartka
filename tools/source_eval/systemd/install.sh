#!/bin/bash
# install.sh -- the Suwayomi server the source_eval dev tool measures with.
#
# Installs one systemd *user* unit into ~/.config/systemd/user:
#   kartka-suwayomi-eval.service      its OWN Suwayomi on 127.0.0.1:4590
#                                     (rootDir ~/.local/share/kartka-source-eval/
#                                     suwayomi), up only while a unit that
#                                     Requires= it runs
# and removes the retired jobs (the weekly run and the uptime probe): the app
# checks the sources itself since 2026-12-29 (lib/source_health/eval/).
# The live Suwayomi (:4567, deploy/suwayomi) is never touched: the evaluator
# installs every candidate extension (~570) into the server it talks to.
#
# Needs the live deploy's pinned release (~/services/suwayomi/app/current,
# from deploy/suwayomi/install.sh) for the JRE and jar, uv, curl, jq, and the
# repo checked out at ~/src/kartka (the unit runs tools/source_eval from there).
# No root. Idempotent.
#
# Usage:
#   ./install.sh                install or update the unit
#   ./install.sh --verify-only  check the unit, start the eval server once
#   ./install.sh --help

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
readonly SCRIPT_DIR
readonly EVAL_DIR="${SCRIPT_DIR%/systemd}"
readonly EXPECTED_DIR="${HOME}/src/kartka/tools/source_eval"
readonly UNIT_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
readonly APP_CURRENT="${HOME}/services/suwayomi/app/current"
readonly SERVER_UNIT="kartka-suwayomi-eval.service"
readonly RETIRED=(
	kartka-source-eval-probe.timer kartka-source-eval-full.timer
	kartka-source-eval-probe.service kartka-source-eval-full.service
)

log() { echo "==> $*"; }
ok() { echo "  ok: $*"; }
die() {
	echo "install.sh: $*" >&2
	exit 1
}

usage() { sed -n '2,/^$/p' "$0" | sed -E 's/^# ?//'; }

require() {
	[[ ${EUID} -ne 0 ]] || die "run as your normal user, not root (sudo strips the user bus)"
	local c
	for c in curl jq systemctl systemd-run cmp; do
		command -v "${c}" >/dev/null || die "missing command: ${c}"
	done
	command -v uv >/dev/null || [[ -x ${HOME}/.local/bin/uv ]] || die "missing uv"
	[[ ${EVAL_DIR} == "${EXPECTED_DIR}" ]] ||
		die "run from ${EXPECTED_DIR} (the unit points there), not ${EVAL_DIR}"
	[[ -x ${APP_CURRENT}/jre/bin/java && -f ${APP_CURRENT}/bin/Suwayomi-Server.jar ]] ||
		die "no Suwayomi release at ${APP_CURRENT}: run deploy/suwayomi/install.sh first"
}

# Stop and remove the jobs an earlier version of this script installed.
remove_retired() {
	local f
	for f in "${RETIRED[@]}"; do
		[[ -e ${UNIT_DIR}/${f} ]] || continue
		systemctl --user disable --now "${f}" >/dev/null 2>&1 || true
		rm -f "${UNIT_DIR:?}/${f}"
		ok "removed ${f}"
	done
	systemctl --user daemon-reload
}

install_unit() {
	mkdir -p "${UNIT_DIR}" "${HOME}/.local/share/kartka-source-eval/suwayomi"
	# An earlier hand-run transient unit of the same name blocks the real one.
	systemctl --user reset-failed "${SERVER_UNIT}" 2>/dev/null || true
	cmp -s "${SCRIPT_DIR}/${SERVER_UNIT}" "${UNIT_DIR}/${SERVER_UNIT}" && return
	install -m 0644 "${SCRIPT_DIR}/${SERVER_UNIT}" "${UNIT_DIR}/${SERVER_UNIT}"
	systemctl --user daemon-reload
	ok "installed ${SERVER_UNIT}"
}

sync_venv() {
	local uv_bin
	uv_bin="$(command -v uv || echo "${HOME}/.local/bin/uv")"
	"${uv_bin}" sync --frozen --project "${EVAL_DIR}" --quiet
	ok "source_eval venv in sync"
}

verify_cmd() {
	require
	cmp -s "${SCRIPT_DIR}/${SERVER_UNIT}" "${UNIT_DIR}/${SERVER_UNIT}" ||
		die "${SERVER_UNIT} not installed or stale"
	ok "unit installed and current"
	# Start the eval server as a dependency of a one-off waiter; it stops
	# again on its own afterwards (StopWhenUnneeded).
	systemd-run --user --wait --quiet --collect \
		-p "Requires=${SERVER_UNIT}" -p "After=${SERVER_UNIT}" \
		"${SCRIPT_DIR}/eval_server_ready.sh" || die "eval server did not come up"
	ok "eval Suwayomi answers on 127.0.0.1:4590 with the Keiyoushi store"
}

main() {
	case "${1:-}" in
	"")
		require
		remove_retired
		install_unit
		sync_venv
		log "done; check with ${SCRIPT_DIR}/install.sh --verify-only"
		;;
	--verify-only) verify_cmd ;;
	-h | --help) usage ;;
	*) die "unknown argument '$1' (try --help)" ;;
	esac
}

main "$@"
