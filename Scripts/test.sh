#!/bin/bash
# Runs the test suite. Extra arguments go to `swift test`, e.g. --filter Policy
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh
swift test ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} "$@"
