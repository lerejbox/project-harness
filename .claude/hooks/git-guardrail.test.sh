#!/usr/bin/env bash
set -eu
# The outer check runs the suite once. Setup fixtures run check repeatedly.
[ -z "${HARNESS_SETUP_TESTING:-}" ] || exit 0
cd "$(git rev-parse --show-toplevel)"
for name in $(git rev-parse --local-env-vars); do unset "$name"; done
node .github/guardrail-tests "$(command -v bash)"
