#!/bin/bash

# ============================================================================
# Gate step: the self-tests of the shell scripts, all against fakes (no phone,
# no agent, no build). A step of its own, as .gate-inputs skips it while no
# script changed; together with the format check it went over the 60 s cap on
# a loaded PC.
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# The deploy script against fakes (no phone, no port 47391).
scripts/test_deploy.sh

# When run.sh builds the web bundle and when it reuses it (a fake fvm).
scripts/test_build_web.sh

# When build_android.sh runs a flutter step before its own (a fake fvm).
scripts/test_build_android.sh

# The agent flows' reader-header parsing (no agent needed).
tools/agent/flows/test_reader_nav.sh

# The agent's fault history and `hits` tagging (no agent needed).
tools/agent/test_agent_hits.sh
