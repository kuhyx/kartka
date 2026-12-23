#!/bin/bash

# ============================================================================
# Gate step: the format check and the script self-tests. Capped like
# test_shard.sh when run from an agent session.
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly CAPPED="${HOME}/.claude/scripts/capped.sh"
pre=()
if [[ -x "${CAPPED}" && -z "${CI:-}" ]]; then pre=("${CAPPED}"); fi
export CAP_MEM="${CAP_MEM:-4G}" CAP_CPU_PCT="${CAP_CPU_PCT:-20}"

"${pre[@]}" fvm dart format --set-exit-if-changed lib test desktop

# The deploy script against fakes (no phone, no port 47391).
scripts/test_deploy.sh

# When run.sh builds the web bundle and when it reuses it (a fake fvm).
scripts/test_build_web.sh

# The agent flows' reader-header parsing (no agent needed).
tools/agent/flows/test_reader_nav.sh

# The agent's fault history and `hits` tagging (no agent needed).
tools/agent/test_agent_hits.sh

python3 scripts/test_test_bundle.py
