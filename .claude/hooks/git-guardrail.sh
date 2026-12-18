#!/usr/bin/env bash
# The configured command maps launcher failures to a blocking exit.
exec node "$(dirname "$0")/../../.github/run-hook"
