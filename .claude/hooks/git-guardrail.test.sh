#!/usr/bin/env bash
set -eu
# The outer check runs the suite once. Setup fixtures run check repeatedly.
[ -z "${HARNESS_SETUP_TESTING:-}" ] || exit 0
cd "$(git rev-parse --show-toplevel)"
# Run the suite itself and both adapters under the TypeScript preset's package type.
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
. .github/offline.sh "$fixture"
mkdir -p "$fixture"/{.github,.codex,.claude/hooks}
echo '{"type":"module"}' > "$fixture/package.json"
cp .github/{package.json,guardrail,guardrail-tests,run-hook} "$fixture/.github/"
# Exercise the installed policy and keep the two adapters in sync.
node -e '
  const assert = require("node:assert/strict")
  const source = require("./.claude/settings.json")
  const installed = require("./.github/installed-settings.json")
  if (require("node:fs").existsSync(".github/harness-version")) {
    for (const rule of installed.permissions.deny) assert.ok(source.permissions.deny.includes(rule), rule)
  } else {
    assert.deepEqual(source.hooks, installed.hooks)
    assert.deepEqual(source.permissions.deny, [])
  }
'
cp .github/installed-settings.json "$fixture/.claude/settings.json"
cp .claude/hooks/git-guardrail.sh "$fixture/.claude/hooks/"
cp .codex/hooks.json "$fixture/.codex/"
if [ ! -f .github/harness-version ]; then
  # Exercise both the shared checkout's hook and the linked checkout's hook.
  mkdir -p "$fixture/source"/{.github,.claude,scripts}
  cp .github/{guardrail,package.json,distribution.cjs} "$fixture/source/.github/"
  cp .claude/settings.json "$fixture/source/.claude/"
  cp scripts/setup "$fixture/source/scripts/"
  (
    cd "$fixture/source"
    git init -q -b dev
    git remote add origin https://github.com/lerejbox/project-harness.git
    git add .
    git -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm source
    git worktree add -qb topic .claude/worktrees/topic
    node <<'NODE'
const assert = require('node:assert/strict')
const {spawnSync} = require('node:child_process')
const nested = '.claude/worktrees/topic'
function edit(cwd, file, expected) {
  const input = JSON.stringify({tool_name:'Edit',tool_input:{file_path:file}})
  const result = spawnSync(process.execPath, ['.github/guardrail'], {cwd,input,encoding:'utf8'})
  assert.equal(result.status, expected, result.stderr)
  if (expected === 0) assert.equal(result.stdout, 'pass')
  else assert.match(result.stderr, /enforcement file/)
}
edit('.', '.github/guardrail', 0)
edit('.', nested+'/.claude/settings.json', 0)
edit(nested, '.github/guardrail', 0)
require('node:fs').mkdirSync(nested+'/.harness')
edit('.', nested+'/.github/guardrail', 2)
NODE
  )
fi
cd "$fixture"
node .github/guardrail-tests "$(command -v bash)"
