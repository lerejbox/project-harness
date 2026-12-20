#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."

# Check must run on the combined PR tree for both development and release.
workflow=.github/workflows/check.yml
grep -qx '  pull_request:' "$workflow"
grep -qx '        run: bash scripts/check' "$workflow"
if grep -Eq '^    if:|^ +ref:|^ +branches(-ignore)?:' "$workflow"; then
  echo 'Expected Check on every PR with the default merge checkout' >&2
  exit 1
fi

# Exercise the source rule without contacting GitHub.
rule=$(sed -n '/^          if .*BASE.*main/,/^          fi$/p' .github/workflows/harness.yml)
test -n "$rule"
export REPO=lerejbox/project-harness BASE=main
SOURCE_REPO=$REPO SOURCE=dev bash -eu -c "$rule; exit 2"
for source in "$REPO topic" "fork/project-harness dev"; do
  SOURCE_REPO=${source% *} SOURCE=${source#* } bash -eu -c "$rule" && exit 1
done
echo 'Release source and CI checks passed'
cmp .agents/skills/release/SKILL.md .claude/skills/release/SKILL.md
node --test .github/release-merge.test.cjs
