#!/usr/bin/env bash
# Tests for harness-files.sh: which changed paths count as harness files.
# scripts/check runs this file.
cd "$(dirname "$0")" || exit 1
set -o pipefail
stub=$(mktemp -d) || exit 1
trap 'rm -rf "$stub"' EXIT
. ./offline.sh "$stub" || exit 1
# Read from a pull request: a path it adds to harness-paths counts as harness for it, and a path it
# removes still counts until the removal merges. gh is stubbed: pull request 7 adds foo.sh to the
# list, removes scripts/check from it, and changes foo.sh, scripts/check, the list and src/app.py.
cat > "$stub/gh" <<'STUB' || exit 1
#!/usr/bin/env bash
case "$*" in
  *"pulls/7 --jq .changed_files"*) echo 4 ;;
  *"pulls/7/files"*"harness-paths"*) printf '@@ -1,3 +1,3 @@\n # A comment line.\n+foo.sh\n-scripts/check\n+# An added comment.\n' ;;
  *"pulls/7/files"*) printf 'foo.sh\n.github/harness-paths\nscripts/check\nsrc/app.py\n' ;;
  # Pull request 8 adds foo.sh and lists it, and changes nothing else.
  *"pulls/8 --jq .changed_files"*) echo 2 ;;
  *"pulls/8/files"*"harness-paths"*) printf '@@ -1 +1,2 @@\n # A comment line.\n+foo.sh\n' ;;
  *"pulls/8/files"*) printf 'foo.sh\n.github/harness-paths\n' ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$stub/gh" || exit 1
export PATH="$stub:$PATH"
offline_tools "$stub" gh || exit 1
fail=0

# expect <harness|other> <path>
expect() {
  local want=$1 path=$2 got
  [ -n "$(printf '%s\n' "$path" | bash ./harness-files.sh)" ] && got=harness || got=other
  [ "$got" = "$want" ] || { echo "FAIL: expected $want, got $got: $path" >&2; fail=1; }
}

expect harness 'AGENTS.md'
expect harness 'CODING_STANDARDS.md'
expect harness 'docs/memory/checkout.md'
expect harness 'MEMORY.md'
expect other 'docs/usage.md'
expect harness 'scripts/check'
# scripts/check discovers new shell suites before anyone lists them by name.
expect harness 'scripts/new.test.sh'
expect harness 'client/scripts/installer.test.sh'
expect other 'scripts/new.test.sh.bak'
expect other 'scripts/fixtures/example.test.sh'
expect other 'tests/example.test.sh'
expect harness '.claude/settings.json'
expect harness '.claude/skills/implement/SKILL.md'
# Skills' one source, which Codex reads, and Codex's project settings.
expect harness '.agents/skills/implement/SKILL.md'
expect harness '.codex/config.toml'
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
expect other 'docs/agents-guide.md'
expect other 'docs/MYAGENTS.md'
expect other 'src/my.github/x.yml'
# In any folder, as harness-paths says.
expect harness 'docs/AGENTS.md'
expect harness 'packages/web/AGENTS.md'
expect harness 'packages/web/.github/workflows/check.yml'
expect harness 'packages/web/scripts/check'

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

got=$(REPO=owner/repo bash ./harness-files.sh 7 | tr '\n' ' ') || exit 1
[ "$got" = "foo.sh .github/harness-paths scripts/check " ] || { echo "FAIL: pull request adding foo.sh to the list gave harness files: $got" >&2; fail=1; }
got=$(REPO=owner/repo bash ./harness-files.sh --other 7 | tr '\n' ' ') || exit 1
[ "$got" = "src/app.py " ] || { echo "FAIL: pull request adding foo.sh to the list gave other files: $got" >&2; fail=1; }
got=$(REPO=owner/repo bash ./harness-files.sh --other 8) || exit 1
[ -z "$got" ] || { echo "FAIL: pull request adding and listing only foo.sh is not harness-only; other files: $got" >&2; fail=1; }

[ "$fail" -eq 0 ] && echo "harness-files tests: passed."
exit "$fail"
