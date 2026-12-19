#!/usr/bin/env bash
# Exercise nested test discovery with the template's unmodified check.
set -eu
cd "$(dirname "$0")/.."
# Installed copies can run project commands that need the real project tree.
if [ -f .github/harness-version ]; then exit 0; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd)
. .github/offline.sh "$work"
export HOME="$work" PATH="$work/bin:$PATH" CI=1 BASE_REF=main
unset HARNESS_SETUP_TESTING HARNESS_TEMPLATE_DIR
mkdir "$work/bin"
for tool in lychee gitleaks; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$work/bin/$tool"
  chmod +x "$work/bin/$tool"
done
cat > "$work/bin/semgrep" <<'EOF'
#!/usr/bin/env bash
exit "${SEMGREP_STATUS:-0}"
EOF
chmod +x "$work/bin/semgrep"
unset SEMGREP_STATUS

repo="$work/project"
git init -q "$repo"
mkdir -p "$repo"/{scripts,.github,.claude/hooks} "$work/template"
cp scripts/{check,scan-base.sh,scan-code,scan-secrets} "$repo/scripts/"
cd "$repo"
offline_tools "$work/bin" lychee semgrep gitleaks
git -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m base
git update-ref refs/remotes/origin/main HEAD
echo @AGENTS.md > CLAUDE.md
touch .github/harness-version
echo skills= > .github/harness-choices
for skill in fast-path implement release retro standards-review writing-for-agents; do
  mkdir -p ".agents/skills/$skill" ".claude/skills/$skill"
  touch ".agents/skills/$skill/SKILL.md" ".claude/skills/$skill/SKILL.md"
done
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
dispatch .claude/hooks .github custom scripts
export HARNESS_SETUP_TESTING=1
dispatch .claude/hooks .github custom scripts
export HARNESS_TEMPLATE_DIR="$work/template" HARNESS_SETUP_NO_INSTALL=1
dispatch custom
echo 'echo changed >> ran' > scripts/suite.test.sh
dispatch custom changed
if SEMGREP_STATUS=2 bash scripts/check > log 2>&1; then
  echo "FAIL: nested check accepted a failed code scan" >&2
  exit 1
fi
grep -q 'semgrep could not finish the scan (exit 2)' log
grep -q '^FAIL: Semgrep' log
