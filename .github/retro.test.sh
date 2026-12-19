#!/usr/bin/env bash
# Check the instructions available before either provider loads Retro.
set -eu
fail() { echo "Retro: $*" >&2; exit 1; }
grep -qx '@AGENTS.md' CLAUDE.md || fail 'Claude must load the shared project rules'
for provider in .agents .claude; do
  skill="$provider/skills/retro/SKILL.md"
  header=$(sed -n '2,/^---$/p' "$skill")
  if grep -Eq '^(disable-model-invocation|user-invocable):' <<< "$header"; then
    fail "$skill must allow both user and agent invocation by default"
  fi
  grep -qx 'name: retro' <<< "$header" || fail "$skill must be named retro"
  grep -Eq '^description: .*user requests.*mistake.*rework.*routine correction' <<< "$header" ||
    fail "$skill needs both triggers and the exception for routine corrections"
done
grep -Eq 'mistake.*rework.*retro/SKILL.md.*routine correction' AGENTS.md ||
  fail 'Both providers need the automatic Retro trigger in the project instructions'
grep -Eq 'project-specific.*repository.*AGENTS.md' AGENTS.md ||
  fail 'Project lessons need a shared repository entry point'
grep -Eq 'personal.*settings.*instructions.*memories.*explicitly requests' AGENTS.md ||
  fail 'Personal and provider files require explicit scope'
for skill in .{agents,claude}/skills/retro/SKILL.md; do
  grep -Eiq 'report.only.*advisory.*approval.*qualifying' "$skill" ||
    fail "$skill must limit approval requests to qualifying changes"
  grep -Eiq 'separate approval.*inference' "$skill" ||
    fail "$skill must separate inferred changes"
  grep -Eiq 'After approval.*only in this repository.*implementation request' "$skill" ||
    fail "$skill must separate project filing from implementation"
  if grep -Eiq 'generic|upstream|lerejbox/project-harness|public issue' "$skill"; then
    fail "$skill must keep every finding in this project"
  fi
done
if grep -Eiq 'shar(e|ing).*improvements|upstream.*issue' AGENTS.md; then
  fail 'Project instructions must keep Retro local'
fi
