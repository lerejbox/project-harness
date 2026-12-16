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
git -C "$template" init -q && git -C "$template" add -A
# Keep the executable bit from this checkout's index; Windows checkouts do not carry it on disk.
(cd "$here" && git ls-files -s) | awk '$1 == "100755" { print $4 }' | while IFS= read -r f; do
  [ -f "$template/$f" ] && git -C "$template" update-index --chmod=+x -- "$f"
done
git -C "$template" commit -qm template
export HARNESS_TEMPLATE_DIR="$template" HARNESS_SETUP_NO_INSTALL=1

# Stubs. gh logs each call; "repo create" makes a bare remote from the template and clones it.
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
      git clone -q --bare "$HARNESS_TEMPLATE_DIR" "$GH_REMOTES/$3.git"
      git clone -q "$GH_REMOTES/$3.git" "$3"
    fi
    # The repo's visibility; set GH_STUB_VISIBILITY empty for a repo whose visibility cannot be read.
    [ "$2" = view ] && echo "${GH_STUB_VISIBILITY-PRIVATE}" ;;
  # The conclusion of the newest Harness run, empty when there is none.
  run) [ "$2" = list ] && echo "${GH_STUB_HARNESS_RUN:-}" ;;
  label) [ "$2" = list ] && sed -n 's/^label create \([^ ]*\).*/\1/p' "$GH_LOG" | sort -u ;;
  api)
    # A free plan refuses rulesets on a private repo, reading them as well as adding one.
    [ "${GH_STUB_RULESET:-ok}" = ok ] || { echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1; }
    case "$*" in
      # How many active Actions policies allow pull_request_target for harness.yml; "error" fails the read.
      *actions/policies*) [ "${GH_STUB_POLICY:-0}" = error ] && exit 1; echo "${GH_STUB_POLICY:-0}" ;;
      *POST*)
        basename "$PWD" >> "$GH_REMOTES/rulesets"
        [ "$(git rev-parse HEAD)" = "$(git ls-remote origin refs/heads/main | cut -f1)" ] && echo "ruleset added after the push" >> "$GH_LOG" ;;
      # The status checks a branch's rules require: GH_STUB_RULES holds those of a ruleset under another name.
      *rules/branches/*) [ -z "${GH_STUB_RULES:-}" ] || printf '%s\n' $GH_STUB_RULES ;;
      *rulesets*) grep -qx "$(basename "$PWD")" "$GH_REMOTES/rulesets" 2>/dev/null && echo "project-harness checks" ;;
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

# The same answers give the same files.
out=$(new_project demo-again) || fail "second setup --new exited non-zero: $out"
[ "$(git -C "$work/demo-again" rev-parse "HEAD^{tree}")" = "$(git -C "$repo" rev-parse "HEAD^{tree}")" ] \
  || fail "two projects set up with the same answers differ: $(git -C "$work" diff --no-index --stat demo demo-again 2>&1 | tail -3)"

# A missing prerequisite stops setup before it creates anything.
: > "$GH_LOG"
out=$(GH_STUB_AUTH=1 new_project nologin) && fail "setup went ahead with gh signed out"
echo "$out" | grep -q "gh auth login" || fail "setup did not say to run gh auth login: $out"
grep -q "^repo create" "$GH_LOG" && fail "setup created a repo with a prerequisite missing"
out=$(GH_STUB_VERSION=2.80.0 new_project oldgh) && fail "setup went ahead with gh 2.80.0"
echo "$out" | grep -q "2.94" || fail "setup did not name the gh version it needs: $out"

# A refused ruleset (a private repo on a free plan) is reported, not fatal, and not asked for once refused.
: > "$GH_LOG"
out=$(GH_STUB_RULESET=refused new_project freeplan) || fail "setup failed when GitHub refused the ruleset: $out"
echo "$out" | grep -qi "paid plan" || fail "setup did not explain the refused ruleset: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "setup asked for a ruleset after GitHub refused to list them"

# With no --description, AGENTS.md keeps its placeholder: setup warns, and --verify fails until it is replaced.
out=$(new_project nodesc --description "") || fail "setup --new with no description exited non-zero: $out"
echo "$out" | grep -q "AGENTS.md line 3" || fail "setup did not warn that AGENTS.md still has its placeholder description: $out"
out=$(cd "$work/nodesc" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with the placeholder description in AGENTS.md"
echo "$out" | grep -q "AGENTS.md line 3" || fail "setup --verify did not name the placeholder in AGENTS.md: $out"

# Answers typed at the prompts; Enter takes the default. In order: repo, visibility, name, description,
# agents (2: codex), language (3: other), grill, retro (yes), maintain, auto-merge, required checks, advanced.
: > "$GH_LOG"
out=$(cd "$work" && printf 'typed\n\nTyped Project\nTyped at the prompt.\n2\n3\n\nyes\n\n\n\n\n' | bash "$setup" 2>&1) \
  || fail "setup with typed answers exited non-zero: $out"
grep -qx "repo create typed --template lerejbox/project-harness --private --clone" "$GH_LOG" \
  || fail "typed answers did not create a private repo named typed"
[ "$(sed -n 1p "$work/typed/AGENTS.md")" = "# Typed Project" ] || fail "typed project name did not reach AGENTS.md"
grep -qx "agents=codex" "$work/typed/.github/harness-choices" || fail "typed answer 2 did not choose Codex: $(cat "$work/typed/.github/harness-choices")"
[ -d "$work/typed/.agents/skills/retro" ] && [ ! -d "$work/typed/.agents/skills/grill" ] \
  || fail "typed skill answers did not install retro alone: $(ls "$work/typed/.agents/skills")"

# --- Agents and skills -----------------------------------------------------------------

skills_in() { (cd "$1" && ls "$2" 2>/dev/null | tr '\n' ' '); }

# The defaults: Claude Code only, and the required skills only, in .agents/skills with Claude Code's copy.
[ "$(skills_in "$repo" .agents/skills)" = "code-review implement writing-for-agents " ] \
  || fail "default skills are not exactly the required three: $(skills_in "$repo" .agents/skills)"
diff -r "$repo/.agents/skills" "$repo/.claude/skills" >/dev/null || fail "default: .claude/skills is not a copy of .agents/skills"
grep -qx "agents=claude" "$repo/.github/harness-choices" || fail "default: harness-choices does not record Claude Code"
out=$(new_project results) || fail "setup --new for the results exited non-zero: $out"
echo "$out" | grep -q "^Results:" || fail "setup printed no results: $out"
echo "$out" | grep -q "verified *Git guardrail" || fail "results do not show Claude Code's guardrail verified: $out"
echo "$out" | grep -q "disabled *Optional skills not installed: grill retro maintain" || fail "results do not list the optional skills left out: $out"
echo "$out" | grep -q "Codex:" && fail "results show Codex for a Claude Code project: $out"
echo "$out" | grep -q "unverified *Harness check: no run yet" || fail "results do not show the Harness check unverified on a new private repo: $out"
echo "$out" | grep -q "maintain skill" && fail "setup's next steps name maintain, which is not installed: $out"
# The installed harness text never points to a skill that is not installed.
refs=$(cd "$repo" && grep -rnE '(skills/|`|/)(grill|retro|maintain)([`/ ]|$)' AGENTS.md CODING_STANDARDS.md .agents .claude docs .github 2>/dev/null)
[ -z "$refs" ] || fail "harness text points to skills left out: $refs"
out=$(cd "$repo" && bash scripts/check 2>&1) || fail "scripts/check fails on a project with no optional skills: $out"

# Codex only: no Claude Code copy; the results show what Codex lacks.
out=$(new_project codexonly --agents codex --skills grill) || fail "setup --agents codex exited non-zero: $out"
[ -d "$work/codexonly/.claude/skills" ] && fail "codex: setup left Claude Code's copy of the skills"
[ "$(skills_in "$work/codexonly" .agents/skills)" = "code-review grill implement writing-for-agents " ] \
  || fail "codex: skills are not the required three plus grill: $(skills_in "$work/codexonly" .agents/skills)"
grep -qx "agents=codex" "$work/codexonly/.github/harness-choices" || fail "codex: harness-choices does not record Codex"
echo "$out" | grep -q "pending *Git guardrail: not set up for Codex" || fail "codex: results do not show the guardrail pending: $out"
echo "$out" | grep -q "Supervise Codex" || fail "codex: results do not say to supervise Codex: $out"
echo "$out" | grep -q "unsupported *Harness files" || fail "codex: results do not show harness-file asks unsupported: $out"
echo "$out" | grep -q "Claude Code:" && fail "codex: results show a Claude Code section: $out"
echo "$out" | grep -q "Open the project in Codex" || fail "codex: next steps do not name Codex: $out"
out=$(cd "$work/codexonly" && bash scripts/setup --verify 2>&1) || fail "codex: setup --verify failed: $out"

# Both agents and every optional skill.
out=$(new_project bothagents --agents both --skills grill,retro,maintain) || fail "setup --agents both exited non-zero: $out"
[ "$(skills_in "$work/bothagents" .claude/skills)" = "code-review grill implement maintain retro writing-for-agents " ] \
  || fail "both: Claude Code's copy lacks skills: $(skills_in "$work/bothagents" .claude/skills)"
grep -qx "agents=claude codex" "$work/bothagents/.github/harness-choices" || fail "both: harness-choices does not record both agents"
echo "$out" | grep -q "Claude Code:" && echo "$out" | grep -q "Codex:" || fail "both: results do not show both agents: $out"
echo "$out" | grep -q "maintain skill" || fail "both: next steps do not mention maintain: $out"

# Wrong answers stop setup before it creates a repo.
: > "$GH_LOG"
out=$(new_project badagent --agents gemini) && fail "setup accepted --agents gemini"
echo "$out" | grep -q "claude codex both" || fail "setup did not list the agents it supports: $out"
out=$(new_project badskill --skills deploy) && fail "setup accepted --skills deploy"
echo "$out" | grep -q "grill retro maintain" || fail "setup did not list the optional skills: $out"
grep -q "^repo create" "$GH_LOG" && fail "setup created a repo for a wrong answer"

# A rerun keeps the saved agents and skills.
out=$(cd "$work/codexonly" && bash scripts/setup --yes 2>&1 </dev/null) || fail "codex: rerunning setup failed: $out"
[ -z "$(git -C "$work/codexonly" status --porcelain)" ] || fail "codex: rerunning setup with --yes changed files: $(git -C "$work/codexonly" status --porcelain)"
# A rerun changes them: Claude Code added, grill dropped, retro copied from the template.
out=$(cd "$work/codexonly" && bash scripts/setup --agents both --skills retro --yes 2>&1 </dev/null) || fail "codex: rerunning setup to add Claude Code failed: $out"
[ "$(skills_in "$work/codexonly" .claude/skills)" = "code-review implement retro writing-for-agents " ] \
  || fail "codex to both: Claude Code's copy is not the new skill set: $(skills_in "$work/codexonly" .claude/skills)"
diff -r "$work/codexonly/.agents/skills/retro" "$template/.agents/skills/retro" >/dev/null || fail "codex to both: retro is not the template's"
echo "$out" | grep -q "Changed files" || fail "codex to both: setup did not say to review the changed files: $out"

# A required skill deleted by hand fails --verify, and a rerun puts it back.
rm -rf "$work/bothagents/.agents/skills/code-review" "$work/bothagents/.claude/skills/code-review"
out=$(cd "$work/bothagents" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with code-review deleted"
echo "$out" | grep -q ".agents/skills/code-review/SKILL.md is missing" || fail "setup --verify did not name the missing code-review: $out"
(cd "$work/bothagents" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "rerunning setup did not restore code-review"
[ -f "$work/bothagents/.agents/skills/code-review/SKILL.md" ] && [ -f "$work/bothagents/.claude/skills/code-review/SKILL.md" ] \
  || fail "rerunning setup did not put code-review back in both folders"
[ -z "$(git -C "$work/bothagents" status --porcelain)" ] || fail "restoring code-review left other changes: $(git -C "$work/bothagents" status --porcelain)"

# An edit made only in Claude Code's copy fails scripts/check, and a rerun stops rather than lose it.
printf 'edited\n' >> "$work/bothagents/.claude/skills/implement/SKILL.md"
out=$(cd "$work/bothagents" && bash scripts/check 2>&1) && fail "scripts/check passed with .claude/skills differing from .agents/skills"
echo "$out" | grep -q ".claude/skills differs from .agents/skills" || fail "scripts/check did not name the differing copy: $out"
out=$(cd "$work/bothagents" && bash scripts/setup --yes 2>&1 </dev/null) && fail "rerunning setup went ahead over an edit in .claude/skills"
tail -1 "$work/bothagents/.claude/skills/implement/SKILL.md" | grep -qx edited || fail "rerunning setup lost the edit in .claude/skills"
git -C "$work/bothagents" checkout -q -- .claude

# --- The Harness check's trigger, and auto-merge held until a Harness run starts ----------

# results_for ENV...: reruns setup on the results project with stubbed GitHub answers and prints its Harness line.
results_for() { (cd "$work/results" && env "$@" bash scripts/setup --yes 2>&1 </dev/null) | grep "Harness check:"; }
line=$(results_for GH_STUB_VISIBILITY=PUBLIC)
echo "$line" | grep -q "blocked *Harness check: GitHub blocks" && echo "$line" | grep -q "Actions policy" \
  || fail "public repo with no policy: Harness not shown blocked with the policy fix: $line"
line=$(results_for GH_STUB_VISIBILITY=PUBLIC GH_STUB_POLICY=1)
echo "$line" | grep -q "unverified *Harness check: an Actions policy allows" || fail "public repo with a policy: Harness not shown allowed but unverified: $line"
line=$(results_for GH_STUB_VISIBILITY=PUBLIC GH_STUB_POLICY=error)
echo "$line" | grep -q "unverified *Harness check: setup could not read this public repo's Actions policies" \
  || fail "public repo, policies unreadable: Harness not shown unverified: $line"
line=$(results_for GH_STUB_VISIBILITY=)
echo "$line" | grep -q "unverified *Harness check: setup could not read the repo's visibility" || fail "unknown visibility: Harness not shown unverified: $line"
line=$(results_for GH_STUB_VISIBILITY=PUBLIC GH_STUB_POLICY=1 GH_STUB_HARNESS_RUN=startup_failure)
echo "$line" | grep -q "blocked *Harness check: its last run failed to start" || fail "startup failure: Harness not shown blocked: $line"
line=$(results_for GH_STUB_VISIBILITY=PUBLIC GH_STUB_HARNESS_RUN=success)
echo "$line" | grep -q "verified *Harness check: its last run started" || fail "a Harness run that started: not shown verified: $line"
[ -z "$(git -C "$work/results" status --porcelain)" ] || fail "reading the Harness check's trigger changed files"

# Auto-merge is held until a Harness run has started here, and setup never adds a policy itself.
: > "$GH_LOG"
out=$(new_project heldmerge --auto-merge yes) || fail "setup --auto-merge yes on a new project exited non-zero: $out"
[ -f "$work/heldmerge/.github/optional/auto-merge.yml" ] && [ ! -f "$work/heldmerge/.github/workflows/auto-merge.yml" ] \
  || fail "setup turned auto-merge on before any Harness run started"
echo "$out" | grep -q "pending *Auto-merge: not turned on" || fail "results do not say auto-merge is held: $out"
grep -q "label create two-way-door" "$GH_LOG" && fail "setup created the door labels for held auto-merge"
for vars in "GH_STUB_VISIBILITY=PUBLIC" "GH_STUB_VISIBILITY=PUBLIC GH_STUB_POLICY=1" "GH_STUB_VISIBILITY=" "GH_STUB_HARNESS_RUN=startup_failure"; do
  out=$(cd "$work/heldmerge" && env $vars bash scripts/setup --auto-merge yes --yes 2>&1 </dev/null) || fail "held auto-merge ($vars): setup failed: $out"
  [ -f "$work/heldmerge/.github/workflows/auto-merge.yml" ] && fail "setup turned auto-merge on with $vars"
done
grep -q "actions/policies.*POST\|POST.*actions/policies" "$GH_LOG" && fail "setup tried to add an Actions policy"
out=$(cd "$work/heldmerge" && GH_STUB_HARNESS_RUN=success bash scripts/setup --auto-merge yes --yes 2>&1 </dev/null) || fail "auto-merge after a Harness run: setup failed: $out"
[ -f "$work/heldmerge/.github/workflows/auto-merge.yml" ] || fail "setup did not turn auto-merge on once a Harness run had started"

# --- Advanced settings: more protected files -------------------------------------------

proj="$work/bothagents"
out=$(cd "$proj" && bash scripts/setup --advanced yes --protect "config/deploy.yml; infra/" --yes 2>&1 </dev/null) || fail "protecting more files failed: $out"
grep -qx "config/deploy.yml" "$proj/.github/harness-paths" && grep -qx "infra/" "$proj/.github/harness-paths" \
  || fail "protected files are not in .github/harness-paths"
grep -qF '"Edit(**/config/deploy.yml)"' "$proj/.claude/settings.json" && grep -qF '"Edit(**/infra/**)"' "$proj/.claude/settings.json" \
  || fail "protected files have no ask rules"
grep -qx "protect=config/deploy.yml infra/" "$proj/.github/harness-choices" || fail "protected files were not saved: $(cat "$proj/.github/harness-choices")"
out=$(cd "$proj" && bash scripts/check 2>&1) || fail "scripts/check fails after protecting more files: $out"
before=$(git -C "$proj" status --porcelain)
(cd "$proj" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "rerunning setup with protected files failed"
[ "$(git -C "$proj" status --porcelain)" = "$before" ] || fail "rerunning setup with --yes changed the protected files"
# A path removed by hand is put back on a rerun.
grep -vx "infra/" "$proj/.github/harness-paths" > "$work/paths" && cp "$work/paths" "$proj/.github/harness-paths"
(cd "$proj" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "rerunning setup to reapply protected files failed"
grep -qx "infra/" "$proj/.github/harness-paths" || fail "rerunning setup did not reapply the saved protected folder"
# Dropping one removes its line and its ask rule, and leaves valid JSON.
(cd "$proj" && bash scripts/setup --protect "infra/" --yes >/dev/null 2>&1 </dev/null) || fail "dropping a protected file failed"
grep -qx "config/deploy.yml" "$proj/.github/harness-paths" && fail "a dropped protected file is still in .github/harness-paths"
grep -qF "config/deploy.yml" "$proj/.claude/settings.json" && fail "a dropped protected file still has its ask rule"
(cd "$proj" && bash scripts/setup --protect none --yes >/dev/null 2>&1 </dev/null) || fail "dropping every protected file failed"
grep -q "^protect=" "$proj/.github/harness-choices" && fail "protect none left a saved list"
grep -qF "infra/" "$proj/.claude/settings.json" && fail "protect none left the folder's ask rule"
if command -v jq >/dev/null 2>&1; then
  jq empty "$proj/.claude/settings.json" 2>/dev/null || fail "dropping protected files broke .claude/settings.json: $(cat "$proj/.claude/settings.json")"
fi
[ -z "$(git -C "$proj" status --porcelain)" ] || fail "protecting then dropping files did not restore the files: $(git -C "$proj" diff)"
out=$(cd "$proj" && bash scripts/setup --protect "../outside" --yes 2>&1 </dev/null) && fail "setup protected a path outside the project"
echo "$out" | grep -q "inside the project" || fail "setup did not explain the refused path: $out"
out=$(cd "$proj" && bash scripts/setup --protect "AGENTS.md" --yes 2>&1 </dev/null) || fail "protecting a harness path failed: $out"
echo "$out" | grep -q "AGENTS.md is a harness path already" || fail "setup did not say AGENTS.md is protected already: $out"
grep -q "^protect=" "$proj/.github/harness-choices" && fail "a path the harness already protects was saved as an extra"
# The advanced settings keep their values when not asked for.
(cd "$proj" && bash scripts/setup --one-way-doors "Database migrations" --yes >/dev/null 2>&1 </dev/null) || fail "setting a one-way door failed"
(cd "$proj" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "rerunning setup with a one-way door failed"
grep -qx -- "- Database migrations" "$proj/docs/agents/one-way-doors.md" 2>/dev/null || fail "a rerun without advanced settings dropped the one-way door"

# --- Rerunning setup to change a choice -------------------------------------------

# Nothing to change: no files to review, and the ruleset setup added is not asked for again.
: > "$GH_LOG"
out=$(cd "$repo" && bash scripts/setup --yes 2>&1 </dev/null) || fail "rerunning setup with nothing to change failed: $out"
echo "$out" | grep -q "Changed files" && fail "rerunning setup with nothing to change said files changed: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "rerunning setup asked again for the ruleset it already added"
# A ruleset under another name that already requires Check and Harness is enough.
grep -vx "demo-again" "$GH_REMOTES/rulesets" > "$work/rulesets"; cp "$work/rulesets" "$GH_REMOTES/rulesets"
: > "$GH_LOG"
out=$(cd "$work/demo-again" && GH_STUB_RULES="Check Harness" bash scripts/setup --yes 2>&1 </dev/null) \
  || fail "rerunning setup with an equivalent ruleset failed: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "setup asked for a ruleset when one under another name already requires Check and Harness"
# Rerunning on a free plan does not ask again for the refused ruleset.
: > "$GH_LOG"
out=$(cd "$work/freeplan" && GH_STUB_RULESET=refused bash scripts/setup --yes 2>&1 </dev/null) || fail "rerunning setup on a free plan failed: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "rerunning setup on a free plan asked again for the refused ruleset"
echo "$out" | grep -q "HTTP 403" && fail "rerunning setup on a free plan repeated GitHub's 403: $out"

out=$(cd "$repo" && GH_STUB_HARNESS_RUN=success bash scripts/setup --auto-merge yes --one-way-doors "Database migrations; Emails sent to users" --yes 2>&1 </dev/null) \
  || fail "rerunning setup to turn auto-merge on failed: $out"
echo "$out" | grep -q "Changed files" || fail "rerunning setup that changed files did not say to review them: $out"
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

# A CLAUDE.md hides AGENTS.md from Claude Code, so scripts/check and --verify fail on one, at the root or in a
# subfolder, and name the fix. A CLAUDE.md that only imports AGENTS.md passes.
says_fold_claude_md() { echo "$1" | grep "CLAUDE.md" | grep "AGENTS.md" | grep -q "delete"; }
printf '# Our notes\n\nUse tabs.\n' > "$repo/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) && fail "scripts/check passed with a CLAUDE.md beside AGENTS.md"
says_fold_claude_md "$out" || fail "scripts/check did not say to move CLAUDE.md's rules into AGENTS.md and delete it: $out"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with a CLAUDE.md beside AGENTS.md"
says_fold_claude_md "$out" || fail "setup --verify did not say to move CLAUDE.md's rules into AGENTS.md and delete it: $out"
printf '@AGENTS.md\n' > "$repo/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) || fail "scripts/check failed on a CLAUDE.md that only imports AGENTS.md: $out"
rm "$repo/CLAUDE.md"
mkdir -p "$repo/packages/web"
printf '# Web notes\n' > "$repo/packages/web/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) && fail "scripts/check passed with a CLAUDE.md in a subfolder"
echo "$out" | grep -q "packages/web/CLAUDE.md" || fail "scripts/check did not name packages/web/CLAUDE.md: $out"
rm -r "$repo/packages"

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
  # setup edits these; on macOS and Linux git skips a hook that has lost its executable bit.
  for file in .githooks/pre-commit scripts/check; do
    git -C "$repo" ls-files -s -- "$file" | grep -q "^100755" || fail "$language: setup dropped the executable bit from $file"
  done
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

# --- Existing projects ------------------------------------------------------------------

# A project with its own README, .gitignore, Claude settings, npm scripts, Python tools and a CRLF file.
existing_project() {
  local repo="$work/$1"
  git init -q --bare "$work/remotes/$1.git"
  git init -q "$repo"
  printf '# %s\n' "$1" > "$repo/README.md"
  printf 'node_modules/\n.env*\n' > "$repo/.gitignore"
  mkdir -p "$repo/.claude"
  printf '{\n  "permissions": {\n    "allow": ["Bash(npm test)"]\n  }\n}\n' > "$repo/.claude/settings.json"
  printf '{\n  "name": "%s",\n  "scripts": { "lint": "eslint .", "test": "vitest run" }\n}\n' "$1" > "$repo/package.json"
  printf '{}\n' > "$repo/package-lock.json"
  printf '[lint]\nselect = ["F"]\n' > "$repo/ruff.toml"
  printf 'version = 1\n\n[[package]]\nname = "pytest"\n' > "$repo/uv.lock"
  printf 'line one\r\nline two\r\n' > "$repo/notes.txt"
  git -C "$repo" add -A && git -C "$repo" commit -qm "Existing work"
  git -C "$repo" remote add origin "$work/remotes/$1.git"
  git -C "$repo" push -q -u origin main
  git -C "$repo" remote set-head origin main
}

adopt() { # name, then any extra flags
  local name=$1
  shift
  (cd "$work/$name" && bash "$setup" --existing --name "Proj" --description "An existing project." \
    --auto-merge no --one-way-doors none --required-checks yes --push yes --yes "$@" 2>&1 </dev/null)
}

if ! command -v jq >/dev/null 2>&1; then
  echo "setup.test.sh: existing-project cases skipped; they need jq (CI has it)." >&2
else
  existing_project proj
  repo="$work/proj"
  : > "$GH_LOG"
  out=$(adopt proj) || fail "setup --existing exited non-zero: $out"
  [ "$(git -C "$repo" branch --show-current)" = adopt-harness ] || fail "setup --existing did not work on an adopt-harness branch"
  [ "$(sed -n 1p "$repo/AGENTS.md")" = "# Proj" ] || fail "existing: AGENTS.md title is not the project name"
  [ "$(cat "$repo/README.md")" = "# proj" ] || fail "existing: setup changed the project's README.md"
  jq -e '.permissions.allow | index("Bash(npm test)")' "$repo/.claude/settings.json" >/dev/null 2>&1 \
    || fail "existing: the project's own allow rule was lost from .claude/settings.json"
  jq -e '.permissions.ask | index("Edit(**/scripts/check)")' "$repo/.claude/settings.json" >/dev/null 2>&1 \
    || fail "existing: .claude/settings.json did not gain the harness's ask rules"
  grep -q "git-guardrail.sh" "$repo/.claude/settings.json" || fail "existing: .claude/settings.json did not gain the git guardrail hook"
  [ "$(grep -cx "node_modules/" "$repo/.gitignore")" -eq 1 ] && grep -qx '\*.pem' "$repo/.gitignore" \
    || fail "existing: .gitignore is not the project's lines plus the harness's: $(cat "$repo/.gitignore")"
  grep -qF "npm run --silent lint" "$repo/scripts/check" && grep -qF "npm run --silent test" "$repo/scripts/check" \
    || fail "existing: scripts/check does not run the project's npm lint and test scripts"
  grep -qF "uv run --frozen ruff check ." "$repo/scripts/check" && grep -qF "uv run --frozen pytest" "$repo/scripts/check" \
    || fail "existing: scripts/check does not run the project's ruff and pytest"
  grep -qF "npm ci" "$repo/.github/workflows/check.yml" && grep -qF "uv sync --locked" "$repo/.github/workflows/check.yml" \
    || fail "existing: check.yml does not install the project's dependencies"
  grep -qxF "ruff.toml" "$repo/.github/harness-paths" || fail "existing: the project's ruff.toml is not a harness file"
  subjects=$(git -C "$repo" log --format=%s origin/main..HEAD)
  for subject in "Add project-harness" "Normalize line endings to LF" "Configure project-harness"; do
    echo "$subjects" | grep -qx "$subject" || fail "existing: no \"$subject\" commit; commits: $subjects"
  done
  git -C "$repo" show HEAD:notes.txt | grep -q $'\r' && fail "existing: notes.txt still has CRLF line endings"
  [ -n "$(git -C "$repo" ls-remote origin adopt-harness)" ] || fail "existing: setup did not push the adopt-harness branch"
  grep -q "^pr create" "$GH_LOG" || fail "existing: setup did not open the pull request"
  grep -q "^api -X POST" "$GH_LOG" && fail "existing: setup added the ruleset before the Harness workflow is on the default branch"
  echo "$out" | grep -q "after the pull request merges" || fail "existing: setup did not say when to add the required checks"

  # A Claude Code skill of the project's own joins the skills' one source, so the copies stay equal.
  existing_project ownskill
  mkdir -p "$work/ownskill/.claude/skills/deploy"
  printf -- '---\nname: deploy\ndescription: "Deploy the app."\n---\n\nDeploy it.\n' > "$work/ownskill/.claude/skills/deploy/SKILL.md"
  git -C "$work/ownskill" add -A && git -C "$work/ownskill" commit -qm "Own skill"
  out=$(adopt ownskill) || fail "existing: setup failed on a project with its own Claude Code skill: $out"
  diff -r "$work/ownskill/.claude/skills/deploy" "$work/ownskill/.agents/skills/deploy" >/dev/null 2>&1 \
    || fail "existing: the project's own skill was not copied into .agents/skills"

  # A file of the project's own at a harness path stops setup before it changes anything.
  existing_project clash
  printf '# Our own agent notes\n' > "$work/clash/AGENTS.md"
  git -C "$work/clash" add -A && git -C "$work/clash" commit -qm "Own AGENTS.md"
  out=$(adopt clash) && fail "setup --existing went ahead over the project's own AGENTS.md"
  echo "$out" | grep -q "AGENTS.md" || fail "existing: setup did not name the clashing AGENTS.md: $out"
  [ "$(git -C "$work/clash" branch --show-current)" = main ] && [ -z "$(git -C "$work/clash" status --porcelain)" ] \
    || fail "existing: setup changed the project before stopping on a clash"

  # A project's own CLAUDE.md still gets its pull request, so the fix can land there; setup then fails and names the fix.
  existing_project claudemd
  printf '# Our agent notes\n' > "$work/claudemd/CLAUDE.md"
  git -C "$work/claudemd" add -A && git -C "$work/claudemd" commit -qm "Own CLAUDE.md"
  : > "$GH_LOG"
  out=$(adopt claudemd) && fail "setup --existing passed with the project's own CLAUDE.md"
  grep -q "^pr create" "$GH_LOG" || fail "existing: setup did not open the pull request for a project with a CLAUDE.md: $out"
  says_fold_claude_md "$out" || fail "existing: setup did not say to move CLAUDE.md's rules into AGENTS.md and delete it: $out"

  # Uncommitted work stops setup: its commits would sweep it in.
  existing_project dirty
  printf 'draft\n' > "$work/dirty/draft.txt"
  out=$(adopt dirty) && fail "setup --existing went ahead with uncommitted changes"
  echo "$out" | grep -qi "commit" || fail "existing: setup did not say to commit first: $out"
fi

if [ "$failures" -ne 0 ]; then
  echo "setup.test.sh: $failures failed." >&2
  exit 1
fi
echo "setup.test.sh: all passed."
