#!/bin/bash

# ============================================================================
# Gate step: the Kotlin unit tests of the rate limiter's admission rules
# (RateWindow: a download leaves a permit free for a shown page; PaceGate:
# the same in front of a limiter inside the extension; Flights: one call in
# flight per manga, carrying its caller's tier). They run on
# the JVM with a fake clock: no device, no Android runtime. Capped like
# test_shard.sh when run from an agent session.
# ============================================================================

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly CAPPED="${HOME}/.claude/scripts/capped.sh"
pre=()
if [[ -x "${CAPPED}" && -z "${CI:-}" ]]; then pre=("${CAPPED}"); fi
export CAP_MEM="${CAP_MEM:-4G}" CAP_CPU_PCT="${CAP_CPU_PCT:-20}"

"${pre[@]}" scripts/build_android.sh profile gradle \
    :app:testDebugUnitTest --tests '*RateWindowTest' --tests '*PaceGateTest' --tests '*FlightsTest' --tests '*ExtDispatcherTest' --tests '*CloudflareInterceptorTest'
