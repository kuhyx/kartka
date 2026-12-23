#!/bin/bash

# ============================================================================
# Gate step: the format check and the self-tests of the test runner. Capped
# like test_shard.sh when run from an agent session.
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly CAPPED="${HOME}/.claude/scripts/capped.sh"
pre=()
if [[ -x "${CAPPED}" && -z "${CI:-}" ]]; then pre=("${CAPPED}"); fi
export CAP_MEM="${CAP_MEM:-4G}" CAP_CPU_PCT="${CAP_CPU_PCT:-20}"

"${pre[@]}" fvm dart format --set-exit-if-changed lib test desktop

# How test_bundle.py runs a shard and which test files it may leave out.
python3 scripts/test_test_bundle.py
python3 scripts/test_test_receipts.py
