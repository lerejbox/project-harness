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

check_delivery() {
  local rules
  rules=$(sed -n '/^### Issue hygiene/,/^### Leftovers/p' "$1")
  grep -Ei 'settle.*(edit|change).*issue' <<<"$rules" >/dev/null &&
    grep -Ei 'verify.*task.*delivered work' <<<"$rules" >/dev/null &&
    grep -Ei 'closed.*record.*proof.*tick.*keep.*closed' <<<"$rules" >/dev/null &&
    grep -Ei 'reopen.*only.*evidence.*unfinished' <<<"$rules" >/dev/null &&
    grep -Ei 'uncertain.*report.*unchanged' <<<"$rules" >/dev/null || {
      echo "$1: require settlement authority and delivery evidence before correcting a completed issue." >&2
      exit 1
    }
}

check_delivery .agents/skills/maintain/SKILL.md
check_delivery .claude/skills/maintain/SKILL.md

check_closure() {
  grep -Ei 'close.*only.*all.*tasks.*verified.*sub-issues.*closed as completed.*any required PR.*merged into dev' "$1" >/dev/null || {
    echo "$1: apply task, sub-issue and required merge checks together before closing as completed." >&2
    exit 1
  }
}

check_closure .agents/skills/maintain/SKILL.md
check_closure .claude/skills/maintain/SKILL.md

# A mixed checklist cannot be edited while delivery remains uncertain.
for guide in .agents/skills/maintain/SKILL.md .claude/skills/maintain/SKILL.md; do
  grep -Ei 'any task.*uncertain.*report.*unchanged.*checkboxes' "$guide" >/dev/null || exit 1
done
