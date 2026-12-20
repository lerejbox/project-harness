#!/usr/bin/env bash
# Both providers must give the same guidance when maintenance is enabled.
set -eu
if [[ -f .github/harness-choices && ! -f .agents/skills/maintain/SKILL.md ]]; then
  exit 0
fi

check_reachability() {
  grep -Ei 'enable.*disabl.*flag.*fallback' "$1" >/dev/null || {
    echo "$1: check both flag states and fallback reachability before proposing removal." >&2
    exit 1
  }
}

check_reachability .agents/skills/maintain/SKILL.md
check_reachability .claude/skills/maintain/SKILL.md

check_settlement() {
  grep -Ei 'step 3.*each removal.*own commit' "$1" >/dev/null || {
    echo "$1: use step 3 to authorize removals and commit each separately." >&2
    exit 1
  }
}

check_settlement .agents/skills/maintain/SKILL.md
check_settlement .claude/skills/maintain/SKILL.md
