#!/usr/bin/env bash
# Tests for harness-files.sh: which changed paths count as harness files.
# scripts/check runs this file.
cd "$(dirname "$0")" || exit 1
fail=0

# expect <harness|other> <path>
expect() {
  local want=$1 path=$2 got
  [ -n "$(printf '%s\n' "$path" | bash ./harness-files.sh)" ] && got=harness || got=other
  [ "$got" = "$want" ] || { echo "FAIL: expected $want, got $got: $path" >&2; fail=1; }
}

expect harness 'AGENTS.md'
expect harness 'CODING_STANDARDS.md'
expect harness 'scripts/check'
expect harness '.claude/settings.json'
expect harness '.claude/skills/implement/SKILL.md'
expect harness '.githooks/pre-commit'
expect harness '.github/workflows/check.yml'
expect harness 'docs/agents/issue-tracker.md'

expect other 'src/app.py'
expect other 'tests/test_app.py'
expect other 'README.md'
expect other 'GLOSSARY.md'
expect other 'docs/adr/0001-a-decision.md'
# Only the listed path itself, not names that merely start or end the same.
expect other 'scripts/check-links'
expect other 'docs/AGENTS.md'
expect other 'docs/agents-guide.md'

# A mixed list yields only its harness files.
got=$(printf 'src/app.py\nAGENTS.md\ntests/test_app.py\n.github/workflows/check.yml\n' | bash ./harness-files.sh | tr '\n' ' ')
[ "$got" = "AGENTS.md .github/workflows/check.yml " ] || { echo "FAIL: mixed list gave: $got" >&2; fail=1; }

# --other yields the rest, so a caller can tell a mixed pull request from a harness-only one.
got=$(printf 'src/app.py\nAGENTS.md\ntests/test_app.py\n' | bash ./harness-files.sh --other | tr '\n' ' ')
[ "$got" = "src/app.py tests/test_app.py " ] || { echo "FAIL: --other gave: $got" >&2; fail=1; }

expect harness '.claude/settings.local.json'
expect harness '.claude/.gitignore'
# Agents' worktrees live under .claude/ and hold ordinary work.
expect other '.claude/worktrees/12-some-branch/src/app.py'

[ "$fail" -eq 0 ] && echo "harness-files tests: passed."
exit "$fail"
