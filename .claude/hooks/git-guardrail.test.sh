#!/usr/bin/env bash
set -eu
# The outer check runs the suite once. Setup fixtures run check repeatedly.
[ -z "${HARNESS_SETUP_TESTING:-}" ] || exit 0
cd "$(git rev-parse --show-toplevel)"
for name in $(git rev-parse --local-env-vars); do unset "$name"; done
# Run the suite itself and both adapters under the TypeScript preset's package type.
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture"/{.github,.codex,.claude/hooks}
echo '{"type":"module"}' > "$fixture/package.json"
cp .github/{package.json,guardrail,guardrail-tests,run-hook,harness-paths} "$fixture/.github/"
cp .claude/settings.json "$fixture/.claude/"
cp .claude/hooks/git-guardrail.sh "$fixture/.claude/hooks/"
cp .codex/hooks.json "$fixture/.codex/"
cd "$fixture"
node .github/guardrail-tests "$(command -v bash)"
