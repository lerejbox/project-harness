#!/usr/bin/env bash
# Exercise the installed check with inert suites and scanner commands.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd)
. .github/offline.sh "$work"
export HOME="$work" PATH="$work/bin:$PATH" CI=1
unset HARNESS_SETUP_TESTING HARNESS_TEMPLATE_DIR
mkdir "$work/bin"
for tool in lychee semgrep gitleaks; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$work/bin/$tool"
  chmod +x "$work/bin/$tool"
done
offline_tools "$work/bin" lychee semgrep gitleaks

repo="$work/project"
git init -q "$repo"
mkdir -p "$repo"/{scripts,.github,.claude/hooks} "$work/template"
# Installed checks can contain project-specific commands. Supply our own instead.
awk '
  /^# --- Project checks/ { project=1; print "echo project >> ran" }
  /^if \[ "\$fail" -ne 0 \]/ { project=0 }
  !project
' scripts/check > "$repo/scripts/check"
cd "$repo"
echo @AGENTS.md > CLAUDE.md
touch .github/harness-version
echo skills= > .github/harness-choices
for skill in implement standards-review writing-for-agents; do
  mkdir -p ".agents/skills/$skill" ".claude/skills/$skill"
  touch ".agents/skills/$skill/SKILL.md" ".claude/skills/$skill/SKILL.md"
done
touch scripts/scan-code scripts/scan-secrets
for dir in .claude/hooks .github scripts; do
  mkdir -p "$work/template/$dir"
  echo "echo $dir >> ran" > "$dir/suite.test.sh"
  cp "$dir/suite.test.sh" "$work/template/$dir/"
done
echo 'echo custom >> ran' > scripts/custom.test.sh

dispatch() {
  : > ran
  bash scripts/check
  printf '%s\n' "$@" | diff -u - ran
}
dispatch .claude/hooks .github custom scripts project
export HARNESS_SETUP_TESTING=1
dispatch .claude/hooks .github custom scripts project
export HARNESS_TEMPLATE_DIR="$work/template" HARNESS_SETUP_NO_INSTALL=1
dispatch custom project
echo 'echo changed >> ran' > scripts/suite.test.sh
dispatch custom changed project
echo 'exit 1' > scripts/scan-code
if bash scripts/check > log 2>&1; then
  echo "FAIL: nested check accepted a failed code scan" >&2
  exit 1
fi
grep -q '^FAIL: Semgrep' log
