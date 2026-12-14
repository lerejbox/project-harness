#!/usr/bin/env bash
# Tests for scripts/setup. Run: bash scripts/setup.test.sh
# gh, gitleaks, uv, npm and npx are stubbed and nothing is installed, so it runs offline.
# Proving each preset check catches a planted violation needs the real tools: run setup for real.
set -u
# setup --verify runs scripts/check, which runs this file: stop there instead of recursing.
[ -n "${HARNESS_SETUP_TESTING:-}" ] && exit 0
export HARNESS_SETUP_TESTING=1
here=$(cd "$(dirname "$0")/.." && pwd)
# These tests set up projects from this checkout, so they need the template, not a project set up from it.
if [ -f "$here/.github/harness-version" ]; then
  echo "setup.test.sh: skipped; it tests the project-harness template, and this is a project set up from it."
  exit 0
fi
# A git hook exports these; inherited, they point the test repos' git commands at this repo.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX

setup="$here/scripts/setup"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

# Git with no user or system config, so results do not depend on this machine.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$work/gitconfig"
git config --file "$work/gitconfig" init.defaultBranch main
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

# The template: the harness as it is in this checkout, committed in a repo of its own.
template="$work/template"
mkdir -p "$template"
(cd "$here" && git ls-files --cached --others --exclude-standard) | while IFS= read -r f; do
  [ -f "$here/$f" ] || continue
  mkdir -p "$template/$(dirname "$f")"
  cp "$here/$f" "$template/$f"
done
git -C "$template" init -q && git -C "$template" add -A && git -C "$template" commit -qm template
export HARNESS_TEMPLATE_DIR="$template" HARNESS_SETUP_NO_INSTALL=1

# Stubs. gh logs each call; "repo create" makes a bare remote seeded from the template and clones it.
bin="$work/bin"
mkdir -p "$bin" "$work/remotes"
export GH_LOG="$work/gh.log" GH_REMOTES="$work/remotes"
cat > "$bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$1" in
  --version) echo "gh version ${GH_STUB_VERSION:-2.94.0} (2026-01-01)" ;;
  auth) exit "${GH_STUB_AUTH:-0}" ;;
  repo)
    if [ "$2" = create ]; then
      remote="$GH_REMOTES/$3.git"
      git init -q --bare "$remote"
      seed=$(mktemp -d)
      cp -R "$HARNESS_TEMPLATE_DIR/." "$seed/" && rm -rf "$seed/.git"
      git -C "$seed" init -q && git -C "$seed" add -A && git -C "$seed" commit -qm "Initial commit"
      git -C "$seed" push -q "$remote" HEAD:main && rm -rf "$seed"
      git clone -q "$remote" "$3"
    fi ;;
  label) [ "$2" = list ] && sed -n 's/^label create \([^ ]*\).*/\1/p' "$GH_LOG" | sort -u ;;
  api)
    case "$*" in *POST*)
      [ "${GH_STUB_RULESET:-ok}" = ok ] || exit 1
      [ "$(git rev-parse HEAD)" = "$(git ls-remote origin refs/heads/main | cut -f1)" ] && echo "ruleset added after the push" >> "$GH_LOG"
    esac ;;
esac
exit 0
STUB
for tool in gitleaks uv npm npx; do printf '#!/usr/bin/env bash\nexit 0\n' > "$bin/$tool"; done
chmod +x "$bin"/*
export PATH="$bin:$PATH"

# A new project, every answer given as a flag. Prints setup's output; returns its exit code.
new_project() { # name, then any extra flags
  local name=$1
  shift
  (cd "$work" && bash "$setup" --new "$name" --name "Demo" --description "A demo app." \
    --language other --auto-merge no --one-way-doors none --required-checks yes --yes "$@" 2>&1 </dev/null)
}

# --- From scratch ----------------------------------------------------------------

: > "$GH_LOG"
out=$(new_project demo) || fail "setup --new exited non-zero: $out"
repo="$work/demo"
grep -qx "repo create demo --template lerejbox/project-harness --private --clone" "$GH_LOG" \
  || fail "setup --new did not create a private repo from the template; gh calls: $(cat "$GH_LOG")"
[ "$(sed -n 1p "$repo/AGENTS.md")" = "# Demo" ] || fail "AGENTS.md title is not the project name: $(sed -n 1p "$repo/AGENTS.md")"
[ "$(sed -n 3p "$repo/AGENTS.md")" = "A demo app." ] || fail "AGENTS.md line 3 is not the description: $(sed -n 3p "$repo/AGENTS.md")"
[ "$(git -C "$repo" config core.hooksPath)" = ".githooks" ] || fail "setup did not turn the commit hooks on"
for label in feature maintenance research harness; do
  grep -qx "label create $label --force" "$GH_LOG" || fail "setup did not create the $label label with --force"
done
grep -q "^api -X POST repos/{owner}/{repo}/rulesets" "$GH_LOG" || fail "setup did not add the required-checks ruleset"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "setup left uncommitted changes: $(git -C "$repo" status --porcelain)"
[ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse origin/main)" ] || fail "setup did not push its commit to main"
[ "$(cat "$repo/.github/harness-version")" = "$(git -C "$template" rev-parse HEAD)" ] \
  || fail ".github/harness-version does not hold the template commit"

[ "$(git -C "$repo" log -1 --format=%s)" = "Configure project-harness" ] || fail "setup's commit is not \"Configure project-harness\""
# Once on, the ruleset blocks pushes to the default branch, so the push must come first.
grep -qx "ruleset added after the push" "$GH_LOG" || fail "setup added the ruleset before pushing its commit"

# A missing prerequisite stops setup before it creates anything.
: > "$GH_LOG"
out=$(GH_STUB_AUTH=1 new_project nologin) && fail "setup went ahead with gh signed out"
echo "$out" | grep -q "gh auth login" || fail "setup did not say to run gh auth login: $out"
grep -q "^repo create" "$GH_LOG" && fail "setup created a repo with a prerequisite missing"
out=$(GH_STUB_VERSION=2.80.0 new_project oldgh) && fail "setup went ahead with gh 2.80.0"
echo "$out" | grep -q "2.94" || fail "setup did not name the gh version it needs: $out"

# A refused ruleset (a private repo on a free plan) is reported, not fatal.
out=$(GH_STUB_RULESET=refused new_project freeplan) || fail "setup failed when GitHub refused the ruleset: $out"
echo "$out" | grep -qi "paid plan" || fail "setup did not explain the refused ruleset: $out"

# Answers typed at the prompts; Enter takes the default.
: > "$GH_LOG"
out=$(cd "$work" && printf 'typed\n\nTyped Project\nTyped at the prompt.\n3\n\n\n\n' | bash "$setup" 2>&1) \
  || fail "setup with typed answers exited non-zero: $out"
grep -qx "repo create typed --template lerejbox/project-harness --private --clone" "$GH_LOG" \
  || fail "typed answers did not create a private repo named typed"
[ "$(sed -n 1p "$work/typed/AGENTS.md")" = "# Typed Project" ] || fail "typed project name did not reach AGENTS.md"

# --- Rerunning setup to change a choice -------------------------------------------

(cd "$repo" && bash scripts/setup --auto-merge yes --one-way-doors "Database migrations; Emails sent to users" --yes >/dev/null 2>&1) \
  || fail "rerunning setup to turn auto-merge on failed"
[ -f "$repo/.github/workflows/auto-merge.yml" ] && [ ! -f "$repo/.github/optional/auto-merge.yml" ] \
  || fail "auto-merge on did not move the workflow into .github/workflows"
grep -q "two-way-door" "$repo/docs/agents/issue-tracker.md" || fail "auto-merge on did not add the door label line to issue-tracker.md"
grep -qx "label create two-way-door --force" "$GH_LOG" || fail "auto-merge on did not create the two-way-door label"
grep -qx -- "- Database migrations" "$repo/docs/agents/one-way-doors.md" && grep -qx -- "- Emails sent to users" "$repo/docs/agents/one-way-doors.md" \
  || fail "one-way doors were not listed in docs/agents/one-way-doors.md"
[ "$(sed -n 1p "$repo/AGENTS.md")" = "# Demo" ] || fail "rerunning setup with --yes changed the project name"

(cd "$repo" && bash scripts/setup --auto-merge no --one-way-doors none --yes >/dev/null 2>&1) || fail "rerunning setup to turn auto-merge off failed"
[ -f "$repo/.github/optional/auto-merge.yml" ] && [ ! -f "$repo/.github/workflows/auto-merge.yml" ] \
  || fail "auto-merge off did not move the workflow back"
grep -q "two-way-door" "$repo/docs/agents/issue-tracker.md" && fail "auto-merge off left the door label line in issue-tracker.md"
[ -f "$repo/docs/agents/one-way-doors.md" ] && fail "one-way doors none left docs/agents/one-way-doors.md"
git -C "$repo" checkout -q -- . && git -C "$repo" clean -qfd

# --- Verifying the harness ----------------------------------------------------------

(cd "$repo" && bash scripts/setup --verify >/dev/null 2>&1) || fail "setup --verify failed on a freshly set-up project"
grep -v "lychee --offline" "$repo/scripts/check" > "$work/check" && cp "$work/check" "$repo/scripts/check"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with a line removed from scripts/check"
echo "$out" | grep -q "scripts/check" || fail "setup --verify did not name scripts/check: $out"
git -C "$repo" checkout -q -- scripts/check

# --- Language tool sets ---------------------------------------------------------------

# has_tool_set REPO LANGUAGE "settings files" "line in scripts/check" "line in check.yml" "line in pre-commit" "line in .gitignore"
has_tool_set() {
  local repo=$1 language=$2 file
  for file in $3; do
    [ -f "$repo/$file" ] || fail "$language: setup did not write $file"
  done
  for file in $3; do
    case "$file" in package.json | pyproject.toml) continue ;; esac
    grep -qxF "$file" "$repo/.github/harness-paths" || fail "$language: $file is not in .github/harness-paths"
    grep -qF "\"Edit(**/$file)\"" "$repo/.claude/settings.json" || fail "$language: $file has no ask rule in .claude/settings.json"
  done
  grep -qF -- "$4" "$repo/scripts/check" || fail "$language: scripts/check does not run: $4"
  grep -qF -- "$5" "$repo/.github/workflows/check.yml" || fail "$language: check.yml does not run: $5"
  grep -qF -- "$6" "$repo/.githooks/pre-commit" || fail "$language: the commit hook does not run: $6"
  grep -qxF -- "$7" "$repo/.gitignore" || fail "$language: .gitignore does not list $7"
  [ "$(grep -c "^# setup: $language" "$repo/scripts/check")" -eq 1 ] || fail "$language: scripts/check is not wired exactly once"
  [ -z "$(git -C "$repo" status --porcelain)" ] || fail "$language: setup left uncommitted changes"
  if command -v jq >/dev/null 2>&1; then
    jq empty "$repo/.claude/settings.json" 2>/dev/null || fail "$language: .claude/settings.json is no longer valid JSON"
  fi
}

out=$(new_project pyproj --language python) || fail "setup --language python exited non-zero: $out"
has_tool_set "$work/pyproj" python "pyproject.toml ruff.toml pyrightconfig.json" \
  "uv run --frozen ruff format --check ." "uv sync --locked" "ruff format" ".venv/"
(cd "$work/pyproj" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "python: rerunning setup failed"
[ "$(grep -c "^# setup: python" "$work/pyproj/scripts/check")" -eq 1 ] || fail "python: rerunning setup wired the tools a second time"
[ -z "$(git -C "$work/pyproj" status --porcelain)" ] || fail "python: rerunning setup with --yes changed files: $(git -C "$work/pyproj" status --porcelain)"

out=$(new_project tsproj --language typescript) || fail "setup --language typescript exited non-zero: $out"
has_tool_set "$work/tsproj" typescript "package.json eslint.config.js tsconfig.json .prettierrc.json" \
  "npx --no -- eslint ." "npm ci" "prettier --write" "node_modules/"

if [ "$failures" -ne 0 ]; then
  echo "setup.test.sh: $failures failed." >&2
  exit 1
fi
echo "setup.test.sh: all passed."
