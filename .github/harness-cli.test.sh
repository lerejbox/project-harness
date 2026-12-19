#!/usr/bin/env bash
set -eu
node --test "$(dirname "$0")/harness.test.cjs"
