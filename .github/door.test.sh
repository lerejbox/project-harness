#!/usr/bin/env bash
# Discovered by scripts/check on both setup branches.
set -eu
cd "$(dirname "$0")"
node --test door.test.cjs door-snapshot.test.cjs dev-merge.test.cjs close-dev.test.cjs
