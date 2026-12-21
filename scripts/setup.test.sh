#!/usr/bin/env bash
# Tests for scripts/setup. Run: bash scripts/setup.test.sh
# gh, gitleaks, semgrep, uv, npm and npx are stubbed and nothing is installed, so it runs offline.
# Proving each preset check catches a planted violation needs the real tools: run setup for real.
set -u
# setup --verify runs scripts/check, which runs this file: stop there instead of recursing.
[ -n "${HARNESS_SETUP_TESTING:-}" ] && exit 0
export HARNESS_SETUP_TESTING=1
# The outer PR can target dev. These disposable origins start with main only.
# Let each case use its own origin/HEAD or set its own explicit base.
unset BASE_REF
here=$(cd "$(dirname "$0")/.." && pwd)
# These tests set up projects from this checkout, so they need the template, not a project set up from it.
if [ -f "$here/.github/harness-version" ]; then
  echo "setup.test.sh: skipped; it tests the project-harness template, and this is a project set up from it."
  exit 0
fi
setup="$here/scripts/setup"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

check_release_help() {
  local help option
  help=$(bash "$setup" --help) || { fail "setup --help failed"; return; }
  for option in '--new --release TAG' 'dev' 'doctor' '--reviewer' '--tooling-policy' '--pre-commit' '--verify'; do
    [[ "$help" == *"$option"* ]] || fail "setup --help omits $option"
  done
  [[ "$help" == *"--auto-merge no"* ]] || fail "setup --help must show the supported release setting --auto-merge no"
  [[ "$help" == *"node .github/harness.cjs config reviewers"* ]] || fail "setup --help must give a runnable reviewer command"
  [[ "$help" != *"Fixed language presets use individual prompts"* ]] || fail "setup --help describes obsolete preset prompts"
  local example
  example=$(cat <<'EXAMPLE'
  installer=$(mktemp) &&
    curl -fsSL "https://raw.githubusercontent.com/lerejbox/project-harness/$tag/scripts/setup" -o "$installer" &&
    bash "$installer" --new --release "$tag"
EXAMPLE
)
  [[ "$help" == *"$example"* ]] || fail "The example must download and install the same release tag."
}

check_edit_rules() {
  local settings="$1/.claude/settings.json"
  shift
  node -e '
    const {deny, ask = [], allow = []} = require(process.argv[1]).permissions
    if (!deny.includes("Edit(**/.github/guardrail)")) throw Error("Missing guard denial")
    const existing = process.argv[2] === "--existing"
    const files = existing ? process.argv.slice(3) : ["AGENTS.md", ...process.argv.slice(2)]
    for (const file of ["scripts/setup", "scripts/check", ...files]) {
      if (deny.includes("Edit(**/" + file + ")")) throw Error("Unexpected edit denial for " + file)
    }
    if (!existing && [...ask, ...allow].some(rule => /^(Edit|Write)(\(|$)/.test(rule))) process.exit(1)
  ' "$settings" "$@" || fail "unexpected harness edit permissions in $settings"
}

# Git with no user or system config, so results do not depend on this machine.
. "$here/.github/offline.sh" "$work" || exit 1
# Interactive setup detects a project by looking up from its working directory.
if git -C "$work" rev-parse --show-toplevel >/dev/null 2>&1; then
  echo "offline: choose a TMPDIR outside any Git worktree." >&2
  exit 1
fi
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main || exit 1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

# The template: the harness as it is in this checkout, committed in a repo of its own.
template="$work/template"
mkdir -p "$template"
(set -o pipefail
 (cd "$here" && git ls-files --cached --others --exclude-standard -z |
    while IFS= read -r -d '' f; do if [ -f "$f" ]; then printf '%s\0' "$f"; fi; done |
    tar -cf - --null -T -) | tar -xf - -C "$template") || exit 1
git -C "$template" init -q && git -C "$template" add -A
# Keep the executable bit from this checkout's index; Windows checkouts do not carry it on disk.
(cd "$here" && git ls-files -s) | awk '$1 == "100755" { print $4 }' | while IFS= read -r f; do
  [ -f "$template/$f" ] && git -C "$template" update-index --chmod=+x -- "$f"
done
git -C "$template" commit -qam template
export HARNESS_TEMPLATE_DIR="$template" HARNESS_SETUP_NO_INSTALL=1

# Pin a local release without rewriting the README to name it. Keep main ahead.
git -C "$template" tag v9.8.7 || exit 1
echo newer > "$template/only-on-main"
git -C "$template" add only-on-main && git -C "$template" commit -qm newer || exit 1
template_url="file://$template"
case "$OSTYPE" in
  msys*) path=$(cygpath -am "$template") || exit 1
         template_url="file:///$path" ;;
esac
git config --file "$work/gitconfig" url."$template_url".insteadOf https://github.com/lerejbox/project-harness.git || exit 1
[ "$(git ls-remote https://github.com/lerejbox/project-harness.git refs/tags/v9.8.7 | cut -f1)" = "$(git -C "$template" rev-parse refs/tags/v9.8.7)" ] ||
  { echo "offline: the release tag did not resolve to the local template." >&2; exit 1; }
export GIT_ALLOW_PROTOCOL=file
unset GH_REPO
[ "$GH_TOKEN" = dummy ] && [ -d "$GH_CONFIG_DIR" ] && [ "$GIT_ALLOW_PROTOCOL" = file ] ||
  { echo "offline: setup needs the isolated GitHub and Git settings." >&2; exit 1; }
# Stubs. gh logs each call and rejects repository creation.
bin="$work/bin"
mkdir -p "$bin" "$work/remotes"
export GH_LOG="$work/gh.log" GH_REMOTES="$work/remotes"
cat > "$bin/gh" <<'STUB' || exit 1
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
if [[ -n "${GH_STUB_FAIL_AT:-}" && "$*" = *"$GH_STUB_FAIL_AT"* ]]; then
  echo "gh: private-diagnostic" >&2
  exit 1
fi
case "$1" in
  --version) echo "gh version ${GH_STUB_VERSION:-2.94.0} (2026-01-01)" ;;
  auth)
    case "${GH_STUB_CHANGE:-}" in
      ignored) mkdir -p .git/info; echo AGENTS.md >> .git/info/exclude; echo mine > AGENTS.md ;;
      unrelated) echo mine > notes.txt ;;
      branch) git symbolic-ref HEAD refs/heads/other ;;
      origin) git remote set-url origin "$GH_REMOTES/other.git" ;;
    esac
    exit "${GH_STUB_AUTH:-0}" ;;
  repo) exit 99 ;;
  label)
    if [ "$2 $3" = "create feature" ]; then
      remote="$GH_REMOTES/$(basename "$PWD").git"
      case "${GH_STUB_CHANGE:-}" in
        other-before)
          git -C "$remote" fetch -q --no-tags "$HARNESS_TEMPLATE_DIR" HEAD:refs/heads/other &&
            git -C "$remote" symbolic-ref HEAD refs/heads/other || exit 1 ;;
        other-during)
          mkdir -p "$remote/hooks" || exit 1
          cat > "$remote/hooks/post-receive" <<'HOOK' || exit 1
#!/usr/bin/env bash
read -r old new ref
git update-ref refs/heads/other "$new" && git symbolic-ref HEAD refs/heads/other
HOOK
          chmod +x "$remote/hooks/post-receive" || exit 1 ;;
      esac
    fi
    if [ "${GH_STUB_CHANGE:-}" = late ]; then echo mine > .github/private.txt; fi
    if [ "${GH_STUB_CHANGE:-}" = after-labels ] && [ "$2 $3" = "create two-way-door" ]; then
      git symbolic-ref HEAD refs/heads/moved || exit 1
    fi
    case "${GH_STUB_EDIT:-}" in
      .github/harness-choices|.github/reviewer-settings|scripts/check) echo '# local edit' >> "$GH_STUB_EDIT" || exit 1 ;;
    esac
    if [ -n "${GH_STUB_LABEL_ERROR:-}" ]; then echo "$GH_STUB_LABEL_ERROR" >&2; exit 1; fi
    [ "$2" = list ] && sed -n 's/^label create \([^ ]*\).*/\1/p' "$GH_LOG" | sort -u ;;
  api)
    # Dependabot's settings: one file per protection. GH_STUB_DEPENDABOT=refused is a user without admin rights;
    # GH_STUB_DEPENDABOT=unreadable refuses only reads, as a network error would.
    case "$*" in *vulnerability-alerts* | *automated-security-fixes*)
      case "${GH_STUB_DEPENDABOT:-ok}:$*" in
        partial:*"-X PUT"*automated-security-fixes) echo "gh: updates refused (HTTP 403)" >&2; exit 1 ;;
        refused:* | unreadable:api\ repos/*) echo "gh: private-diagnostic (HTTP 403)" >&2; exit 1 ;;
      esac
      case "$2" in -X) endpoint=$4 ;; *) endpoint=$2 ;; esac
      dependabot="$GH_REMOTES/$(basename "$PWD").${endpoint##*/}"
      case "$*" in
        *"-X PUT"*) touch "$dependabot" ;;
        *"-X DELETE"*) rm -f "$dependabot" ;;
        *vulnerability-alerts*) [ -f "$dependabot" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
        *automated-security-fixes*"--jq"*) [ -f "$dependabot" ] && echo true || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
        *) [ -f "$dependabot" ] && echo '{"enabled":true}' || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
      esac
      exit 0 ;;
    esac
    project="$GH_REMOTES/$(basename "$PWD")"
    case "$*" in
      *actions/workflows/check.yml/dispatches*)
        [ "$(git rev-parse HEAD)" = "$(git ls-remote origin refs/heads/main | cut -f1)" ] || exit 2
        [[ "$*" = *"ref=main"* ]] || exit 3
        echo 155; exit 0 ;;
      *actions/runs/155/attempts/1/jobs*)
        echo "Check success"; exit 0 ;;
      *actions/runs/155*)
        case "$*" in *html_url*) printf 'https://github.com/fixture/demo/actions/runs/155 ' ;; esac
        printf '155 workflow_dispatch .github/workflows/check.yml main %s completed success 1\n' "${GH_STUB_HEAD:-$(git rev-parse HEAD)}"
        exit 0 ;;
      *".full_name"*) echo "fixture/$(basename "$PWD")"; exit 0 ;;
      *".permissions.admin"*) echo true; exit 0 ;;
      *".default_branch"*) echo main; exit 0 ;;
      *".visibility"*) if [ -f "$project.public" ]; then echo public; else echo private; fi; exit 0 ;;
      *"POST"*"actions/policies"*)
        cat > "$GH_LOG.policy"
        [ "${GH_STUB_POLICY:-0}" = 0 ] || exit 1
        touch "$project.event"; exit 0 ;;
      *actions/policies/42*) echo "${GH_STUB_EVENT:-exact}"; exit 0 ;;
      *actions/policies/43*)
        # Run the actual gh filter against a second policy, alongside Harness.
        jq -r "$4" <<JSON
{"enforcement":"active","conditions":{"workflow_path":{"include":[".github/workflows/$GH_STUB_WORKFLOW"],"exclude":[]}},"rules":[{"type":"restrict_action_events","parameters":{"allowed_events":["push"]}}]}
JSON
        exit $? ;;
      *actions/policies*)
        [ ! -f "$project.event" ] || echo 42
        [ -z "${GH_STUB_WORKFLOW:-}" ] || echo 43
        exit 0 ;;
    esac
    # A free plan refuses rulesets on a private repo, reading them as well as adding one.
    [ "${GH_STUB_RULESET:-ok}" = ok ] || { echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1; }
    case "$*" in
      *POST*)
        cat > "$GH_LOG.rules"
        [ "${GH_STUB_POST:-ok}" = ok ] || { echo "gh: private-diagnostic (HTTP 403)" >&2; exit 1; }
        basename "$PWD" >> "$GH_REMOTES/rulesets"
        [ "$(git rev-parse HEAD)" = "$(git ls-remote origin refs/heads/main | cut -f1)" ] && echo "ruleset added after the push" >> "$GH_LOG" ;;
      *rules/branches/*)
        if [ -n "${GH_STUB_RULES:-}" ]; then
          for rule in $GH_STUB_RULES; do printf '7\t%s\n' "$rule"; done
        elif grep -qx "$(basename "$PWD")" "$GH_REMOTES/rulesets" 2>/dev/null; then
          printf '7\t%s\n' deletion non_fast_forward pull_request check:Check check:Harness
        fi ;;
      *rulesets/7*) echo "${GH_STUB_ACTIVE:-true}" ;;
      *rulesets*) grep -qx "$(basename "$PWD")" "$GH_REMOTES/rulesets" 2>/dev/null && echo "project-harness checks" ;;
    esac ;;
esac
exit 0
STUB
tools=(gitleaks semgrep uv npm npx)
for tool in "${tools[@]}"; do printf '#!/usr/bin/env bash\nexit 0\n' > "$bin/$tool" || exit 1; done
printf '#!/usr/bin/env bash\necho "${CLAUDE_STUB_VERSION:-2.1.345} (Claude Code)"\n' > "$bin/claude" || exit 1
printf '#!/usr/bin/env bash\necho scanner-noise >&2\nexit "${SCAN_EXIT:-0}"\n' > "$bin/gitleaks" || exit 1
chmod +x "$bin"/* || exit 1
export PATH="$bin:$PATH"
(cd "$work" && offline_tools "$bin" gh "${tools[@]}" claude) || exit 1
mkdir "$work/both" || exit 1
printf '#!/usr/bin/env bash\necho "codex-cli 0.177.4"\n' > "$work/both/codex" || exit 1
chmod +x "$work/both/codex" || exit 1
export PATH="$work/both:$PATH"
offline_tools "$work/both" codex || exit 1

empty_clone() {
  git init -q --bare "$GH_REMOTES/$1.git" &&
    git clone -q "$GH_REMOTES/$1.git" "$work/$1" 2>/dev/null || exit 1
  echo "empty clone $1" >> "$GH_LOG"
}

legacy_project() {
  local clone=$1
  shift
  new_project "$clone" --legacy-prompts "$@"
}

new_project() { # name, then any extra flags
  local name=$1
  shift
  empty_clone "$name"
  (cd "$work/$name" && bash "$setup" --new --release v9.8.7 --name "Demo" --description "A demo app." \
    --language other --auto-merge no --one-way-doors none --required-checks yes --yes "$@" 2>&1 </dev/null)
}

for path_case in flags resume; do
  empty_clone "refused-$path_case"
  (
    set -e
    cd "$work/refused-$path_case"
    install=(bash "$setup" --new --release v9.8.7 --name Demo --description Demo --yes)
    if [ "$path_case" = resume ]; then
      if GH_STUB_HEAD=wrong "${install[@]}" > "$work/interrupted-log" 2>&1; then exit 1; fi
      grep -q -- '--resume' "$work/interrupted-log"
      install=(bash .harness/scripts/setup --resume)
    else
      install+=(--capabilities=2)
    fi
    if GH_STUB_RULESET=refused "${install[@]}" 3>"$work/report" >"$work/refused" 2>&1; then exit 1; fi
    test "$(git branch --show-current)" = dev
    test "$(git rev-parse HEAD)" = "$(git rev-parse origin/dev)"
    test "$(git rev-parse --abbrev-ref '@{upstream}')" = origin/dev
    grep -qi 'main is not protected' "$work/refused"
    grep -qi 'paid plan' "$work/refused"
    if [ "$path_case" = flags ]; then
      grep -Fxq 'installation=verified' "$work/report"
      grep -Fxq 'first_check=verified' "$work/report"
      grep -Fxq 'required_checks=pending' "$work/report"
      grep -Fxq 'required_checks_observed=unknown' "$work/report"
      grep -Fxq 'result=failed' "$work/report"
      if GH_STUB_RULESET=refused bash .harness/scripts/setup --resume >"$work/retry" 2>&1; then exit 1; fi
      grep -qi 'main is not protected' "$work/retry"
      bash .harness/scripts/setup --resume >"$work/retry" 2>&1
      grep -q 'Verified default branch protection' "$work/retry"
      test "$(git branch --show-current)" = dev
    fi
  ) </dev/null
  [ "$?" = 0 ] || { cat "$work/refused" "$work/report"; fail "protection refusal during $path_case"; }
done
check_release_help
out=$(SCAN_EXIT=1 new_project blockedscan) && fail "scanner failure allowed a package push"
grep -q 'Initial commit checks failed' <<< "$out" && [ -z "$(git -C "$work/blockedscan" ls-remote origin)" ] ||
  fail "package scanner failure did not stop before push"
empty_clone choices
(
  set -e
  cd "$work/choices"
  for choice in '--reviewer codex=session' '--language python' '--tooling-policy {}' '--one-way-doors Publish'; do
    if bash "$setup" --new --release v9.8.7 --yes "${choice%% *}" "${choice#* }" > "$work/refusal" 2>&1; then exit 1; fi
    grep -Fq -- "${choice%% *}" "$work/refusal"
    test -z "$(git status --porcelain)"
    test -z "$(git ls-remote origin)"
  done
  git symbolic-ref HEAD refs/heads/trunk
  bash "$setup" --new --release v9.8.7 --name Demo --description Demo --agents codex \
    --skills grill,maintain --pre-commit no --dependabot no --required-checks yes \
    --auto-merge no --language other --one-way-doors none --capabilities=2 3>"$work/report" </dev/null
  grep -Fxq 'pre_commit=disabled' "$work/report"
  grep -Fxq 'required_checks=verified' "$work/report"
  grep -Fxq 'required_checks_observed=on' "$work/report"
  grep -Fxq 'auto_merge=disabled' "$work/report"
  test "$(git branch --show-current)" = dev
  test -f .agents/skills/grill/SKILL.md
  test -f .claude/skills/maintain/SKILL.md
  node -e 'const cfg=require("./.github/harness-config.json")
    if (cfg.commitHook || cfg.dependabot || !cfg.skills.grill || !cfg.skills.maintain) process.exit(1)'
) > "$work/choice-log" 2>&1
[ "$?" = 0 ] || { cat "$work/choice-log" "$work/refusal"; fail "scripted choices"; }
grep -Fq 'node .github/harness.cjs config' "$work/choice-log" &&
  grep -Fq 'bash .harness/scripts/check passes' "$work/choice-log" || fail "incorrect package instructions"
empty_clone equivalent
(
  set -e
  cd "$work/equivalent"
  printf '1\n2\n4\n11\nyes\n' | bash "$setup" --new --release v9.8.7
  set -o pipefail
  git ls-tree -r HEAD | grep -v $'\tAGENTS.md$' > "$work/wizard-tree"
  git -C "$work/choices" ls-tree -r HEAD | grep -v $'\tAGENTS.md$' | diff -u "$work/wizard-tree" -
) > "$work/equivalent-log" 2>&1
[ "$?" = 0 ] || { tail -20 "$work/equivalent-log"; fail "equivalent package"; }
empty_clone flagged
(
  set -e
  cd "$work/flagged"
  bash "$setup" --new --release v9.8.7 --name scripts/Demo --description "Run scripts/build to compile." \
    --agents both --required-checks no --yes </dev/null
  test -f .harness/package.cjs
  grep -Fxq '# scripts/Demo' AGENTS.md
  grep -Fxq 'Run scripts/build to compile.' AGENTS.md
  node -e 'const cfg=require("./.github/harness-config.json")
    if (cfg.protectMain || cfg.autoMerge || !cfg.commitHook || !cfg.dependabot) process.exit(1)'
  node .github/harness.cjs update --check
  # Native Node on Windows cannot launch the shell gh stub directly.
  cat > "$work/doctor-gh.cjs" <<'NODE'
const cp = require('node:child_process')
const spawn = cp.spawnSync
cp.spawnSync = (cmd,args,opts) => cmd === 'gh'
  ? spawn('bash',['-c','exec gh "$@"','gh',...args],opts)
  : spawn(cmd,args,opts)
NODE
  node -r "$work/doctor-gh.cjs" .github/harness.cjs doctor
) > "$work/flag-log" 2>&1
[ "$?" = 0 ] || { cat "$work/flag-log"; fail "flag install"; }
empty_clone onboarding
(
  set -e
  cd "$work/onboarding"
  if bash "$setup" --new --release v9.8.7 --yes --push no > "$work/no-push" 2>&1; then exit 1; fi
  grep -q -- '--push no' "$work/no-push"
  if printf 'no\n' | bash "$setup" --new --release v9.8.7 > "$work/cancel" 2>&1; then exit 1; fi
  [ -z "$(git ls-remote origin)" ]
  [ -z "$(git status --porcelain)" ]
  printf 'yes\n' | bash "$setup" --new --release v9.8.7 > "$work/installed" 2>&1
  grep -Fq 'Ready to work on dev' "$work/installed"
  [ "$(git branch --show-current)" = dev ]
  [ "$(git rev-parse --abbrev-ref '@{upstream}')" = origin/dev ]
  [ "$(git rev-parse origin/dev)" = "$(git rev-parse origin/main)" ]
  [ "$(git symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/main ]
  [ -z "$(git status --porcelain)" ]
  test -f .github/harness-config.json
  bash "$here/.github/retro.test.sh"
  for root in .agents .claude; do
    test -f "$root/skills/retro/SKILL.md"
    test ! -e "$root/skills/grill"
    test -f ".harness/disabled-skills/${root#.}-grill/SKILL.md"
  done
  test -f .harness/manifest.json
  test -f .harness/lib/dev-merge.cjs
  test -f .harness/lib/close-dev.cjs
  grep -Fq 'node .harness/lib/close-dev.cjs' .github/workflows/close-dev.yml
  grep -Fq 'node .harness/lib/close-dev.cjs' .github/workflows/dev-merge.yml
  for file in docs/one-way-doors.md .gitleaks.toml .gitleaksignore .semgrepignore .lycheeignore lychee.toml; do
    [ "$(printf '%s\n' "$file" | bash .github/harness-files.sh)" = "$file" ]
  done
  grep -Fq 'node .harness/lib/dev-merge.cjs' .github/workflows/dev-merge.yml
  node -e 'if (require("./.github/harness-config.json").autoMerge !== true) process.exit(1)'
  test -x .harness/hooks/pre-push
  test -f .harness/scripts/check
  test ! -e scripts
  test ! -e REVIEW.md
  test -f .harness/reviewers/REVIEW.md
  grep -Fq '../lib/review-pass' .harness/scripts/bug-review
  grep -Fq '../lib/review-pass' .harness/scripts/wait-for-checks
  grep -Fq 'run: bash .harness/scripts/check' .github/workflows/check.yml
  test -f .harness/lib/review-pass
  node .harness/lib/issue-drafts.cjs list
  git clone -q . "$work/fresh"
  (cd "$work/fresh" && node .harness/package.cjs verify && node .github/harness.cjs config show)
  grep -Fq '.harness/guides/issue-tracker.md' AGENTS.md
  node .github/harness.cjs config show
  node .harness/package.cjs verify
  for path in .agents/skills/implement/SKILL.md .harness/scripts/check .claude/skills/retro/SKILL.md; do
    if printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$path" | node .github/run-hook; then exit 1; fi
  done
  printf '{"tool_name":"Edit","tool_input":{"file_path":"AGENTS.md"}}' | node .github/run-hook
  if printf '%s %s refs/heads/main %s\n' refs/heads/dev "$(git rev-parse HEAD)" "$(git rev-parse HEAD)" |
    bash .harness/hooks/pre-push; then exit 1; fi
  bash .harness/scripts/setup --resume
  [ "$(git rev-list --count HEAD)" = 1 ]
  mkdir -p docs/memory docs/adr
  echo 'Project lesson' >> AGENTS.md
  sed -i '1s/.*/# Project convention/' CODING_STANDARDS.md
  echo remember > docs/memory/example.md
  echo decision > docs/adr/example.md
  node -e 'const s=require("./.harness/lib/harness-settings.cjs");const {original,cfg}=s.load();cfg.skills.grill=true;s.save(original,cfg)'
  git add -A && git commit -qm 'Project lessons and choices'
  git -C "$template" checkout -q --detach v9.8.7
  echo '# Updated' >> "$template/scripts/check"
  echo 'Never import this' >> "$template/AGENTS.md"
  sed -i '1s/.*/# Official convention/' "$template/CODING_STANDARDS.md"
  echo 'new support' > "$template/docs/agents/new-guide.md"
  git -C "$template" add -A && git -C "$template" commit -qm release
  git -C "$template" tag -a v9.8.8 -m 'New support'
  echo '# No template changes' >> "$template/scripts/check"
  git -C "$template" commit -qam 'Keep both templates'
  git -C "$template" tag v9.8.9
  git -C "$template" checkout -q main
  node .github/harness.cjs update --check | grep -F 'v9.8.9'
  node .github/harness.cjs update v9.8.8 --preview > "$work/preview.json"
  node - "$work/preview.json" <<'NODE'
const assert = require('node:assert/strict')
const {instructions,notes,commit,comparison} = require(process.argv[2])
assert.equal(comparison,'https://github.com/lerejbox/project-harness/compare/v9.8.7...v9.8.8')
assert.match(notes,/New support/)
assert.match(commit,/^[a-f0-9]{40}$/)
assert.deepEqual(Object.keys(instructions),['AGENTS.md','CODING_STANDARDS.md'])
const agents=instructions['AGENTS.md'], standards=instructions['CODING_STANDARDS.md']
assert.equal(agents.after,agents.before+'Never import this\n')
assert.doesNotMatch(agents.before,/Project lesson/)
assert.match(agents.before,/\.harness\/guides\//)
assert.match(standards.before,/^# Coding standards\n/)
assert.match(standards.after,/^# Official convention\n/)
assert.match(require('node:fs').readFileSync('CODING_STANDARDS.md','utf8'),/^# Project convention/)
NODE
  for root in .agents .claude; do
    grep -Fxq 'disable-model-invocation: true' "$root/skills/update/SKILL.md"
    grep -Fq 'allow_implicit_invocation: false' "$root/skills/update/agents/openai.yaml"
  done
  [ -z "$(git status --porcelain)" ]
  git checkout -qb 1-update
  echo edit >> .harness/scripts/check
  if node .github/harness.cjs update v9.8.8; then exit 1; fi
  grep -q '^edit' .harness/scripts/check
  git restore .harness/scripts/check
  echo private > .harness/guides/new-guide.md
  echo '.harness/guides/new-guide.md' >> .git/info/exclude
  if node .github/harness.cjs update v9.8.8; then exit 1; fi
  grep -q '^private' .harness/guides/new-guide.md
  mv .harness/guides/new-guide.md "$work/local-guide"
  node .github/harness.cjs update v9.8.8
  git diff --exit-code HEAD -- AGENTS.md CODING_STANDARDS.md docs .github/harness-config.json
  test -f .agents/skills/grill/SKILL.md
  test -f .harness/guides/new-guide.md
  grep -q '^# Updated' .harness/scripts/check
  node .harness/package.cjs verify
  git commit -qm 'Update harness'
  node .github/harness.cjs update v9.8.9 --preview > "$work/unchanged.json"
  node -e 'require("node:assert/strict").deepEqual(require(process.argv[1]).instructions,{})' "$work/unchanged.json"
  [ -z "$(git status --porcelain)" ]
  bash .harness/scripts/setup --verify
  mv .harness/manifest.json "$work/manifest"
  if node .github/harness.cjs update --check; then exit 1; fi
  if printf '{"tool_name":"Edit","tool_input":{"file_path":".agents/skills/implement/SKILL.md"}}' | node .github/run-hook; then exit 1; fi
  mv "$work/manifest" .harness/manifest.json
)
[ "$?" = 0 ] || { cat "$work/no-push" "$work/cancel" "$work/installed" 2>/dev/null; fail 'new project onboarding'; }
empty_clone interrupted
(
  set -e
  cd "$work/interrupted"
  if printf '\n4\nyes\n' | GH_STUB_HEAD=wrong GH_STUB_RULESET=refused bash "$setup" --release v9.8.7 > "$work/problem" 2>&1; then exit 1; fi
  grep -q -- '--resume' "$work/problem"
  [ "$(git branch --show-current)" = main ]
  [ -z "$(git ls-remote origin refs/heads/dev)" ]
  git branch dev
  bash .harness/scripts/setup --resume
  [ "$(git branch --show-current)" = dev ]
  node -e 'const c=require("./.github/harness-config.json"); if(c.commitHook || c.protectMain) process.exit(1)'
  [ "$(git config --get core.hooksPath)" = .harness/hooks ]
  SCAN_EXIT=1 bash .harness/hooks/pre-commit
  git commit -q --allow-empty -m independent
  tip=$(git rev-parse HEAD)
  if bash .harness/scripts/setup --resume; then exit 1; fi
  [ "$(git rev-parse dev)" = "$tip" ]
)
[ "$?" = 0 ] || { cat "$work/problem"; fail 'resume after interrupted first Check'; }
if [ "${1:-}" = --onboarding ]; then exit "$failures"; fi
# Supplying every supported choice needs no answer about automatic merging.
empty_clone manualmerge
out=$(cd "$work/manualmerge" && bash "$setup" --legacy-prompts --new --release v9.8.7 --name Demo --description Demo \
  --language other --agents codex --skills none --reviewer codex=sample:high --one-way-doors none \
  --pre-commit no --dependabot no --required-checks no </dev/null 2>&1) ||
  fail "scripted release expected an extra choice: $out"
[[ "$out" != *"Merge two-way-door"* ]] || fail "release setup offered unsupported automatic merging"
grep -Fxq 'codex=sample:high' "$work/manualmerge/.github/reviewer-settings" ||
  fail "explicit reviewer choice was lost"

# Windows instructions must name this installation, even when plain bash opens WSL.
case "$OSTYPE" in
  msys*) bash "$setup" --help | grep -Fq "$(cygpath -am /)/bin/bash.exe" ||
    fail "setup does not identify the Git Bash executable" ;;
esac

# A release needs the Git options used by independent door review.
(
  set -e
  git() {
    if [[ " $* " = *" --no-lazy-fetch "* ]]; then
      echo 'unknown option: --no-lazy-fetch' >&2
      return 129
    fi
    command git "$@"
  }
  export -f git
  : > "$GH_LOG"
  if new_project oldgit --required-checks no --dependabot no >"$work/old-git"; then exit 1; fi
  grep -Fq -- '--no-lazy-fetch' "$work/old-git"
  grep -Fq 'Update Git' "$work/old-git"
  test ! -e "$work/oldgit/AGENTS.md"
  test -z "$(git -C "$work/oldgit" ls-remote origin)"
  if grep -Eq 'label create|dispatches' "$GH_LOG"; then exit 1; fi
)
[ "$?" = 0 ] || fail "setup did not stop before installation on unsupported Git"

# The clone can change while setup collects choices and checks prerequisites.
git init -q --bare "$GH_REMOTES/other.git" || exit 1
for change in ignored unrelated branch origin; do
  clone="changed-$change"
  : > "$GH_LOG"
  out=$(GH_STUB_CHANGE="$change" new_project "$clone" --required-checks no --dependabot no) &&
    fail "accepted changed clone ($change)"
  [ ! -e "$work/$clone/scripts" ] && ! grep -q 'label create' "$GH_LOG" &&
    [ -z "$(git -C "$work/$clone" ls-remote origin)" ] || fail "installed into changed clone ($change)"
done
git -C "$work/changed-ignored" check-ignore -q AGENTS.md &&
  grep -qx mine "$work/changed-ignored/AGENTS.md" && grep -qx mine "$work/changed-unrelated/notes.txt" ||
  fail "lost a file created during setup"

(
  set -e
  tar() {
    command tar "$@" || return 1
    echo mine > notes.txt
  }
  export -f tar
  GH_STUB_CHANGE=late legacy_project late --required-checks no --dependabot no >"$work/late-output"
  cd "$work/late"
  for file in notes.txt .github/private.txt; do
    grep -qx mine "$file"
    [ "$(git status --porcelain -- "$file")" = "?? $file" ]
    if git --git-dir="$GH_REMOTES/late.git" cat-file -e "main:$file" 2>/dev/null; then exit 1; fi
  done
  git --git-dir="$GH_REMOTES/late.git" cat-file -e main:.github/harness-version
)
[ "$?" = 0 ] || fail "setup did not leave unrelated files created after extraction untracked"

# A file in the plan can change after local configuration, before the first push.
: > "$GH_LOG"
out=$(GH_STUB_EDIT=scripts/check legacy_project planedit --required-checks no --dependabot no) &&
  fail "accepted a late edit to a planned file"
grep -Fxq '# local edit' "$work/planedit/scripts/check" && grep -Fq 'Nothing was pushed' <<< "$out" &&
  [ -z "$(git -C "$work/planedit" ls-remote origin)" ] && ! grep -q dispatches "$GH_LOG" ||
  fail "a late edit to scripts/check reached the first push or lacked a diagnosis"

# A second writer can initialize another default branch before or during the push.
for change in other-before other-during; do
  : > "$GH_LOG"
  remote="$GH_REMOTES/$change.git"
  out=$(GH_STUB_CHANGE="$change" new_project "$change" --required-checks no --dependabot no) &&
    fail "reported success after origin changed ($change)"
  [ "$(git -C "$remote" symbolic-ref HEAD)" = refs/heads/other ] &&
    git -C "$remote" rev-parse --verify --quiet refs/heads/other >/dev/null &&
    ! git -C "$work/$change" symbolic-ref -q refs/remotes/origin/HEAD &&
    ! grep -q dispatches "$GH_LOG" || fail "lost or misreported the other default branch ($change)"
  if [ "$change" = other-before ]; then
    ! git -C "$remote" rev-parse --verify --quiet refs/heads/main >/dev/null &&
      grep -Fq 'Nothing was pushed' <<< "$out" || fail "pushed into an initialized origin"
  else
    [ "$(git -C "$remote" rev-parse refs/heads/main)" = "$(git -C "$work/$change" rev-parse HEAD)" ] &&
      grep -Fq 'Check has not been dispatched' <<< "$out" || fail "missing recovery guidance after the push"
  fi
done

# Installation, adoption and verification are mutually exclusive, regardless of order.
for first in --verify --existing --new; do
  for last in --new --existing --verify; do
    [ "$first" != "$last" ] || continue
    clone="conflict$first$last"
    empty_clone "$clone"
    : > "$GH_LOG"
    out=$(cd "$work/$clone" && bash "$setup" "$first" "$last" --yes --release v9.8.7 \
      --name Demo --description Project --required-checks no --dependabot no 2>&1) &&
      fail "$first $last succeeded"
    grep -Fq 'Choose one of --new, --existing or --verify' <<< "$out" &&
      [ ! -s "$GH_LOG" ] && [ ! -e "$work/$clone/AGENTS.md" ] &&
      [ -z "$(git -C "$work/$clone" ls-remote origin)" ] ||
      fail "$first $last did not stop before setup"
  done
done

# Failed reconfiguration must leave an ordinary retry possible without forcing hooks on.
(
  set -e
  legacy_project hookretry --agents both --pre-commit no --required-checks no --dependabot no >"$work/hook-log"
  cd "$work/hookretry"
  if GH_STUB_LABEL_ERROR=temporary bash scripts/setup --yes --pre-commit yes >"$work/hook-log" 2>&1; then exit 1; fi
  grep -Fq 'Cannot create' "$work/hook-log"
  grep -Fxq pre_commit=no .github/harness-choices
  [ -z "$(git config --get core.hooksPath)" ]
  # Verification reads the labels after activation. A failed read must also
  # restore a previously disabled hook so the saved choices can be retried.
  if GH_STUB_FAIL_AT='label list' bash scripts/setup --yes --pre-commit yes >"$work/hook-log" 2>&1; then exit 1; fi
  grep -Fq 'Cannot list repository labels' "$work/hook-log"
  grep -Fxq pre_commit=no .github/harness-choices
  [ -z "$(git config --get core.hooksPath)" ]
  bash scripts/setup --yes >"$work/hook-log"
  grep -Fxq pre_commit=no .github/harness-choices
  [ -z "$(git config --get core.hooksPath)" ]
  bash scripts/setup --yes --pre-commit yes >"$work/hook-log"
  grep -Fxq pre_commit=yes .github/harness-choices
  [ "$(git config --get core.hooksPath)" = .githooks ]
  if GH_STUB_FAIL_AT='label list' bash scripts/setup --yes >"$work/hook-log" 2>&1; then exit 1; fi
  grep -Fq 'Cannot list repository labels' "$work/hook-log"
  [ "$(git config --get core.hooksPath)" = .githooks ]
  bash scripts/setup --verify >"$work/hook-log"
)
[ "$?" = 0 ] || fail "a failed hook opt-in left the project unable to retry"

# A partial read of either the insertion or the resulting hook must fail without replacing it.
(
  set -e
  legacy_project hookwrite --required-checks no --dependabot no >"$work/write-log"
  cd "$work/hookwrite"
  policy='{"languages":[],"commit":true,"features":{"format":false,"lint":false,"types":false,"tests":false}}'
  cat() {
    if [ "$#" != 0 ]; then command cat "$@"; return; fi
    local data
    data=$(mktemp) || return 1
    command cat > "$data" || return 1
    if grep -Fq 'node .github/tooling.cjs commit' "$data" &&
       { [ "$interrupt" = insertion ] || grep -q '^#!/' "$data"; }; then
      echo interrupted > "$GH_LOG.interrupted"
      head -c 4 "$data"
      rm -f "$data"
      return 1
    fi
    command cat "$data" && rm -f "$data"
  }
  export -f cat
  for interrupt in hook insertion; do
    git worktree add -q -b "$interrupt" "$work/$interrupt" HEAD
    rm -f "$GH_LOG.interrupted"
    if (cd "$work/$interrupt" && interrupt=$interrupt bash scripts/setup --yes --tooling-policy "$policy") \
        >"$work/write-log" 2>&1; then exit 1; fi
    grep -Fxq interrupted "$GH_LOG.interrupted"
    cmp .githooks/pre-commit "$work/$interrupt/.githooks/pre-commit"
    test -x "$work/$interrupt/.githooks/pre-commit"
    (
      cd "$work/$interrupt"
      test -z "$(git status --porcelain)"
      bash scripts/setup --yes >"$work/retry-log"
      test -z "$(git status --porcelain)"
    )
  done
  unset -f cat
  # Setup validates the pending policy even inside CI. The installed Check
  # must still reject a missing committed policy until we commit the change.
  if ! command -v lychee >/dev/null; then
    lychee() { return 0; }
    export -f lychee
  fi
  export CI=true
  bash scripts/setup --yes --tooling-policy "$policy" >"$work/write-log"
  test -x .githooks/pre-commit
  grep -Fq 'node .github/tooling.cjs commit' .githooks/pre-commit
  if bash scripts/check >"$work/ci-log" 2>&1; then exit 1; fi
  grep -Fq 'Restore .github/tooling.json in the ci snapshot.' "$work/ci-log"
  git add . && git commit -qm 'Enable commit checks'
  bash scripts/check >"$work/ci-log"
)
[ "$?" = 0 ] || fail "setup lost or silently skipped the pre-commit insertion"

# Reviewer settings and the choices that attest them must survive one failed publication.
(
  set -e
  trap 'echo "Selection recovery regression at line $LINENO" >&2' ERR
  legacy_project paired --agents both --pre-commit no --required-checks no --dependabot no >"$work/pair-log"
  cd "$work/paired"
  choices=.github/harness-choices
  reviewer=.github/reviewer-settings
  cat > "$work/publish.cjs" <<'JS'
const fs = require('node:fs')
const path = require('node:path')
const rename = fs.renameSync
fs.renameSync = (from, to) => {
  const file = path.basename(to)
  if (file === 'harness-choices' && process.env.FAULT === 'rename') {
    fs.writeFileSync(process.env.WITNESS, 'failed rename')
    throw Object.assign(Error('cannot rename'), {code:'EIO'})
  }
  rename(from, to)
  if (file === 'reviewer-settings' && fs.readFileSync(to,'utf8').includes('sample:high') &&
      ['reviewer-settings','harness-choices'].includes(process.env.FAULT))
    fs.appendFileSync(path.join(path.dirname(to),process.env.FAULT),'# local edit\n')
}
JS
  preload="$work/publish.cjs"
  export WITNESS="$work/witness"
  case "$OSTYPE" in msys*) preload=$(cygpath -am "$preload"); WITNESS=$(cygpath -am "$WITNESS") ;; esac
  for fault in readonly rename harness-choices reviewer-settings; do
    if [ "$fault" = readonly ]; then node -e 'require("node:fs").chmodSync(process.argv[1],0o444)' "$choices"; fi
    status=0
    FAULT="$fault" NODE_OPTIONS="--require=\"$preload\"" bash scripts/setup --yes --reviewer codex=sample:high \
      --pre-commit yes >"$work/pair-log" 2>&1 || status=$?
    node -e 'require("node:fs").chmodSync(process.argv[1],0o644)' "$choices"
    [ "$status" != 0 ] && [ -z "$(git config --get core.hooksPath)" ] || exit 1
    case "$fault" in
      readonly) grep -Fq "$choices" "$work/pair-log" ;;
      rename) grep -Fxq 'failed rename' "$work/witness" ;;
      *) grep -Fxq '# local edit' ".github/$fault"
         git show "HEAD:.github/$fault" > ".github/$fault" ;;
    esac
    git diff --exit-code -- "$reviewer" "$choices"
  done
  bash scripts/setup --yes --reviewer codex=sample:high --pre-commit yes >"$work/pair-log"
  grep -Fxq codex=sample:high "$reviewer"
  grep -Fxq "reviewer_hash=$(git hash-object --no-filters "$reviewer")" "$choices"
  bash scripts/setup --verify >"$work/pair-log"
)
[ "$?" = 0 ] || fail "failed choices publication lost an earlier selection or a concurrent edit"

# The fixed Python preset also runs uv in both a private copy and the new clone.
(
  set -e
  unset HARNESS_SETUP_NO_INSTALL
  mkdir "$work/preset" "$work/unrelated"
  cat > "$work/preset/uv" <<'STUB'
#!/usr/bin/env bash
set -eu
target=${UV_PROJECT_ENVIRONMENT:-.venv}
mkdir -p "$target"
[ -d .venv ] && [ "$target" -ef .venv ] || { echo redirected > "$GH_LOG.redirected"; exit 1; }
echo "$1" >> "$GH_LOG.uv"
case "$1" in
  add) echo 'version = 1' > uv.lock ;;
  sync) echo installed > .venv/ruff ;;
  run) [ ! -f setup_canary.py ] && [ ! -f tests/test_setup_canary.py ] ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$work/preset/uv"
  export PATH="$work/preset:$PATH" UV_PROJECT_ENVIRONMENT="$work/unrelated"
  offline_tools "$work/preset" uv
  legacy_project pypreset --language python --required-checks no --dependabot no >"$work/preset-log"
  cd "$work/pypreset"
  bash scripts/setup --verify >"$work/preset-log"
  test ! -e "$GH_LOG.redirected"
  grep -Fxq installed .venv/ruff
  for op in add sync run; do grep -Fxq "$op" "$GH_LOG.uv"; done
)
[ "$?" = 0 ] || fail "the Python preset did not confine uv to the local environment"

# A rerun must not overwrite choices edited after confirmation.
(
  set -e
  legacy_project savededit --agents both --pre-commit no --required-checks no --dependabot no >"$work/saved-log"
  cd "$work/savededit"
  for file in .github/harness-choices .github/reviewer-settings; do
    if GH_STUB_EDIT="$file" bash scripts/setup --yes --reviewer codex=sample:high >"$work/saved-log" 2>&1; then
      echo "Overwrote concurrent edits to $file" >&2
      exit 1
    fi
    grep -Fq "$file" "$work/saved-log"
    grep -Fxq '# local edit' "$file"
    git show "HEAD:$file" > "$file"
    git diff --quiet -- .github/harness-choices .github/reviewer-settings
  done
)
[ "$?" = 0 ] || fail "setup did not preserve the edited selection and its companion file"

cp "$setup" "$work/different"
echo '# another installer revision' >> "$work/different"
out=$(setup="$work/different" new_project mismatched) && fail "accepted a different installer"
grep -q 'installer differs' <<< "$out" && [ ! -e "$work/mismatched/AGENTS.md" ] ||
  fail "installer mismatch reached project files or lacked a diagnosis"
out=$(GIT_COMMITTER_NAME='' new_project noidentity --required-checks no --dependabot no) &&
  fail "continued without a committer identity"
grep -q 'Git identity' <<< "$out" && [ ! -e "$work/noidentity/AGENTS.md" ] ||
  fail "Git identity failure left project files or no guidance"
# The optional caller passes one complete policy. Intercept Node's package subprocess
# before Windows can resolve npm outside the suite's Bash stubs.
(
  set -e
  unset CI HARNESS_ALLOW_TOOL_DOWNLOADS
  trap 'echo "Selective setup regression at line $LINENO" >&2' ERR
  offline_tools "$bin" gh "${tools[@]}" claude
  offline_tools "$work/both" codex
  [ "$GIT_ALLOW_PROTOCOL" = file ] && [ "$GH_TOKEN" = dummy ] || exit 1
  cat > "$work/packages.cjs" <<'JS'
const fs = require('node:fs')
const path = require('node:path')
const entry = path.basename(process.argv[1] || '')
// The mixed project also runs the empty-project probes for its Python tools.
if (entry === 'tooling.cjs') {
  const cp = require('node:child_process')
  const {spawnSync} = cp
  cp.spawnSync = (cmd,args,options) => {
    if (!cmd.startsWith('.venv/')) return spawnSync(cmd,args,options)
    if (!fs.existsSync('.venv') || args[0] !== '-I') throw Error('Expected the restored Python environment')
    if (args[1] === '-c' && ['ruff','basedpyright','pytest'].includes(args[3]))
      return {status:0,stdout:'["1.0",["1.0"]]'}
    if (args[2] === 'basedpyright' && args.includes('--outputjson'))
      return {status:0,stdout:'{"summary":{"filesAnalyzed":1}}',stderr:''}
    if ((args[2] === 'ruff' && args.includes('--stdin-filename')) || (args[2] === 'pytest' && args.includes('--version')))
      return {status:0,stdout:''}
    throw Error('Unexpected Python command')
  }
}
if (entry !== 'provision.cjs') return
require('node:child_process').spawnSync = (cmd,args,{cwd}) => {
  const [tool,op,...flags] = args.slice(5)
  if (cmd === 'bash' && tool === 'uv' && flags.includes('--offline')) {
    if (op === 'lock') fs.writeFileSync(path.join(cwd,'uv.lock'),'version = 1\n[[package]]\nname = "demo"\n')
    else if (op === 'sync') {
      fs.mkdirSync(path.join(cwd,'.venv'),{recursive:true})
      fs.writeFileSync(path.join(cwd,'.venv','pyvenv.cfg'),'version = 3.12\n')
    }
    else throw Error('Unexpected uv command')
    return {status:0}
  }
  if (cmd !== 'bash' || tool !== 'npm' || !['install','ci'].includes(op) ||
      flags.includes('--offline') !== (process.env.EXPECT_RETRIEVAL !== 'yes') ||
      !['--ignore-scripts','--no-audit','--no-fund'].every(f=>flags.includes(f))) throw Error('Unexpected command')
  const root = JSON.parse(fs.readFileSync(path.join(cwd,'package.json')))
  const names = Object.keys(root.devDependencies)
  if (op === 'install') {
    if (!flags.includes('--package-lock-only')) throw Error('Expected lock only')
    const packages={'':root}
    for (const name of names) packages['node_modules/'+name]={version:'1.0.0'}
    fs.writeFileSync(path.join(cwd,'package-lock.json'),JSON.stringify({packages}))
  } else for (const name of names) {
    const folder=path.join(cwd,'node_modules',name)
    fs.mkdirSync(folder,{recursive:true})
    const bin=name==='typescript' ? {tsc:'tsc.cjs'} : 'check.cjs'
    fs.writeFileSync(path.join(folder,'package.json'),JSON.stringify({name,version:'1.0.0',bin}))
    const flag={prettier:'--stdin-filepath',eslint:'--stdin',vitest:'--version'}[name]
    if (flag) fs.writeFileSync(path.join(folder,'check.cjs'),`if (!process.argv.includes('${flag}')) process.exit(1)`)
    if (name==='typescript') fs.writeFileSync(path.join(folder,'tsc.cjs'),`
      const project = require(process.argv[process.argv.indexOf('--project')+1])
      if (!process.argv.includes('--noEmit') || !require(project.extends).compilerOptions.strict) process.exit(1)
      if (process.env.FAIL_TSC === 'yes') process.exit(2)
      for (const file of project.files) console.log(file)
    `)
  }
  fs.appendFileSync(path.join(__dirname,'npm.log'),op+'\n')
  if (op === 'ci' && process.env.EDIT_DURING_CI)
    fs.appendFileSync(path.join(cwd,process.env.EDIT_DURING_CI),'# local edit\n')
  if (op === 'ci' && process.env.MOVE_ORIGIN_DURING_CI === 'yes')
    require('node:child_process').execFileSync('git',
      ['remote','set-url','origin',path.resolve(cwd,'../remotes/other.git')],{cwd})
  return {status:0}
}
JS
  preload="$work/packages.cjs"
  case "$OSTYPE" in msys*) preload=$(cygpath -am "$preload") ;; esac
  export NODE_OPTIONS="--require=\"$preload\""
  policy='{"languages":["typescript"],"commit":false,"features":{"format":false,"lint":false,"types":true,"tests":false}}'
  cp "$setup" "$work/saved-setup"
  install_ts() {
    bash "$work/saved-setup" --legacy-prompts --new --yes --release "$1" --agents both --skills retro \
      --description Demo --pre-commit no --dependabot no --required-checks no \
      --tooling-policy "$policy" --capabilities 3>"$work/ts-status"
  }
  check_concurrent_edit() {
    cp .github/harness-configured "$work/before-restore"
    cp .github/tooling.json "$work/before-policy"
    cp .github/tooling-files.json "$work/before-receipt"
    cp scripts/check "$work/before-check"
    if EDIT_DURING_CI=scripts/check bash scripts/setup --yes --tooling-policy "$policy" >"$work/ts-output" 2>&1; then
      echo "Accepted an edit to scripts/check during npm ci" >&2
      exit 1
    fi
    grep -Fxq '# local edit' scripts/check
    grep -Fq scripts/check "$work/ts-output"
    cmp "$work/before-restore" .github/harness-configured
    cmp "$work/before-policy" .github/tooling.json
    cmp "$work/before-receipt" .github/tooling-files.json
    cp "$work/before-check" scripts/check
  }
  : > "$GH_LOG"
  empty_clone tsinvalid
  cd "$work/tsinvalid"
  for bad in '{}' "${policy/\"commit\":false/\"commit\":true}"; do
    if policy="$bad" install_ts v9.8.7 >"$work/ts-output" 2>&1; then exit 1; fi
    grep -qx result=failed "$work/ts-status"
    [ ! -e AGENTS.md ]
    [ ! -e "$work/npm.log" ]
  done
  if grep -Eq 'dispatches|label create' "$GH_LOG"; then exit 1; fi

  # Simulate a machine without package managers, even on a developer PATH.
  without_managers() (
    command() {
      case "$*" in '-v npm'|'-v uv') return 1 ;; esac
      builtin command "$@"
    }
    export -f command
    "$@"
  )
  for manager in npm uv; do
    empty_clone "missing-$manager"
    cd "$work/missing-$manager"
    choices=$policy
    if [ "$manager" = uv ]; then choices=${policy/typescript/python}; fi
    if policy="$choices" without_managers install_ts v9.8.7 >"$work/ts-output" 2>&1; then exit 1; fi
    grep -Fq "Install $manager" "$work/ts-output"
    [ -z "$(find . -mindepth 1 -maxdepth 1 ! -name .git)" ]
  done

  empty_clone tsplan
  cd "$work/tsplan"
  install_ts v9.8.7 > "$work/ts-output"
  remote="$GH_REMOTES/tsplan.git"
  sha=$(git --git-dir="$remote" rev-parse main)
  [ "$sha" = "$(git rev-parse HEAD)" ]
  [ "$(git rev-list --count HEAD)" = 1 ]
  grep -Fq "Waiting for Check run 155 on $sha" "$work/ts-output"
  grep -qx first_check=verified "$work/ts-status"
  for f in .github/{harness-version,harness-choices,harness-configured,tooling.json,tooling-files.json,workflows/check.yml} \
      scripts/setup package.json package-lock.json tsconfig.json .{agents,claude}/skills/retro/SKILL.md; do
    git --git-dir="$remote" show "main:$f" | cmp - "$f"
  done
  [ "$(cat .github/harness-version)" = "$(git -C "$template" rev-parse 'v9.8.7^{commit}')" ]
  grep -qx agents=both .github/harness-choices
  grep -qx skills=retro .github/harness-choices
  for f in .{agents,claude}/skills/{grill,maintain} .prettierrc.json eslint.config.js; do [ ! -e "$f" ]; done
  grep -Fxq tsconfig.json .github/harness-paths
  grep -q 'npm ci' .github/workflows/check.yml
  if grep -q 'tooling.cjs commit' .githooks/pre-commit || git config --get core.hooksPath; then exit 1; fi
  node -e '
    const equal = require("node:assert/strict").deepEqual
    equal(require("./.github/tooling.json"),JSON.parse(process.argv[1]))
    equal(Object.keys(require("./package.json").devDependencies),["typescript"])
  ' "$policy"
  for mode in --yes --verify; do
    bash scripts/setup "$mode" --capabilities 3>"$work/ts-status" > "$work/ts-output"
    grep -qx first_check=pending "$work/ts-status"
    grep -qx pre_commit=disabled "$work/ts-status"
    [ -z "$(git status --porcelain)" ]
    [ "$(git --git-dir="$remote" rev-parse main)" = "$sha" ]
  done
  [ "$(cat "$work/npm.log")" = $'install\nci\nci' ]
  [ "$(grep -c dispatches "$GH_LOG")" = 1 ]
  # With no application files, boundaries or commit checks, verification still needs the enabled compiler.
  mv node_modules "$work/modules"
  if bash scripts/setup --verify --capabilities 3>"$work/ts-status" >"$work/ts-output" 2>&1; then
    echo "Verified TypeScript without node_modules" >&2
    exit 1
  fi
  grep -Fq 'typescript types' "$work/ts-output"
  grep -qx result=failed "$work/ts-status"
  if grep -qx installation=verified "$work/ts-status"; then exit 1; fi
  [ ! -e node_modules ]
  mv "$work/modules" node_modules
  if FAIL_TSC=yes bash scripts/setup --verify >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fq 'typescript types' "$work/ts-output"
  mv tsconfig.json "$work/ts-backup"
  if bash scripts/setup --verify --capabilities 3>"$work/ts-status" >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fq tsconfig.json "$work/ts-output"
  grep -qx result=failed "$work/ts-status"
  mv "$work/ts-backup" tsconfig.json
  if bash scripts/setup --verify --tooling-policy "$policy" >"$work/ts-output" 2>&1; then exit 1; fi
  off='{"languages":["typescript"],"commit":false,"features":{"format":false,"lint":false,"types":false,"tests":false}}'
  bash scripts/setup --yes --tooling-policy "$off" > "$work/ts-output"
  bash scripts/setup --yes > "$work/ts-output"
  node -e 'require("node:assert/strict").deepEqual(require("./.github/tooling.json"),JSON.parse(process.argv[1]))' "$off"
  for f in tsconfig.json package.json package-lock.json; do [ ! -e "$f" ]; done
  [ "$(cat "$work/npm.log")" = $'install\nci\nci' ]
  [ "$(git rev-parse HEAD)" = "$sha" ]
  [ "$(git --git-dir="$remote" rev-parse main)" = "$sha" ]
  [ "$(grep -c dispatches "$GH_LOG")" = 1 ]

  # A policy change rewires checks. Preserve edits made while npm was running.
  check_concurrent_edit
  bash scripts/setup --yes --tooling-policy "$policy" >"$work/ts-output"
  grep -Fxq tsconfig.json .github/harness-paths

  # Check both the absent and previously configured definitions before replacing either.
  doors=docs/agents/one-way-doors.md
  [ ! -e "$doors" ]
  for state in absent configured; do
    : > "$work/expected-doors"
    if [ "$state" = configured ]; then
      printf '%s\n' '# One-way doors' '' '- Send email' > "$doors"
      cp "$doors" "$work/expected-doors"
    fi
    echo '# local edit' >> "$work/expected-doors"
    : > "$work/npm.log"
    if EDIT_DURING_CI="$doors" bash scripts/setup --yes >"$work/ts-output" 2>&1; then
      echo "Accepted a concurrent edit to $doors ($state)" >&2
      exit 1
    fi
    grep -Fxq ci "$work/npm.log"
    grep -Fq "$doors" "$work/ts-output"
    cmp "$work/expected-doors" "$doors"
  done

  # An enabled compiler must work before the first push, even with commit checks off.
  empty_clone tscompiler
  cd "$work/tscompiler"
  : > "$GH_LOG"
  result=0
  FAIL_TSC=yes install_ts v9.8.7 >"$work/ts-output" 2>&1 || result=$?
  refs=$(git ls-remote origin)
  if [ -n "$refs" ] || grep -q dispatches "$GH_LOG"; then
    echo "Published a project with a failing compiler" >&2
    exit 1
  fi
  [ "$result" != 0 ]
  grep -Fq 'typescript types: execution failed' "$work/ts-output"
  grep -qx result=failed "$work/ts-status"
  if grep -Eq '^(installation|first_check)=verified$' "$work/ts-status" || grep -q '^Verified' "$work/ts-output"; then exit 1; fi

  for project in tsmissing tsignored tsrefused; do
    empty_clone "$project"
    cd "$work/$project"
    : > "$GH_LOG"
    tag=v9.8.7
    case "$project" in
      tsmissing) tag=v9.8.6; expected='could not fetch' ;;
      tsignored) mkdir -p .git/info; echo tsconfig.json >> .git/info/exclude; expected=tsconfig.json ;;
      tsrefused) git config remote.origin.receivepack false; expected='Push unconfirmed' ;;
    esac
    if install_ts "$tag" >"$work/ts-output" 2>&1; then exit 1; fi
    grep -Fq "$expected" "$work/ts-output"
    grep -qx result=failed "$work/ts-status"
    refs=$(git ls-remote origin)
    [ -z "$refs" ]
    if grep -q dispatches "$GH_LOG"; then exit 1; fi
    if [ "$project" = tsmissing ]; then [ ! -e AGENTS.md ]; else git rev-parse --verify HEAD >/dev/null; fi
  done

  # An untouched release script can change before staging, during dependency installation.
  empty_clone earlyedit
  cd "$work/earlyedit"
  : > "$GH_LOG"
  if EDIT_DURING_CI=scripts/bug-review install_ts v9.8.7 >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fxq '# local edit' scripts/bug-review
  if [ -n "$(git ls-remote origin)" ]; then echo "Published an edit made during npm ci" >&2; exit 1; fi
  grep -Fq 'scripts/bug-review' "$work/ts-output"
  if grep -Eq 'dispatches|label create' "$GH_LOG"; then exit 1; fi

  # Neither release metadata nor customized text can come from a concurrent edit.
  for file in .github/harness-version AGENTS.md docs/agents/issue-tracker.md .github/harness-configured; do
    project="changed-${file##*/}"
    empty_clone "$project"
    cd "$work/$project"
    : > "$GH_LOG"
    result=0
    EDIT_DURING_CI="$file" install_ts v9.8.7 >"$work/ts-output" 2>&1 || result=$?
    grep -Fxq '# local edit' "$file"
    if [ -n "$(git ls-remote origin)" ]; then echo "Published $file after a concurrent edit" >&2; exit 1; fi
    [ "$result" != 0 ] && grep -Fq "$file" "$work/ts-output" || exit 1
    grep -qx result=failed "$work/ts-status"
    if grep -Eq 'dispatches|label create' "$GH_LOG"; then exit 1; fi
  done

  # A destination change must stop the next repository write, including on reruns.
  empty_clone movedorigin
  cd "$work/movedorigin"
  : > "$GH_LOG"
  if MOVE_ORIGIN_DURING_CI=yes install_ts v9.8.7 >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fq 'branch or origin changed' "$work/ts-output"
  if grep -Eq 'label create|api -X PUT|dispatches' "$GH_LOG"; then
    echo "Changed repository settings after origin moved during npm ci" >&2
    exit 1
  fi
  cd "$work/tsplan"
  git branch moved
  : > "$GH_LOG"
  if GH_STUB_CHANGE=after-labels bash scripts/setup --yes --dependabot yes >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fq 'branch or origin changed' "$work/ts-output"
  grep -Fq 'label create two-way-door' "$GH_LOG"
  if grep -Fq 'api -X PUT' "$GH_LOG"; then exit 1; fi

  # Switching from Decide later to Types changes both kinds of file.
  empty_clone delayed
  cd "$work/delayed"
  policy='{"languages":[],"commit":false,"features":{"format":false,"lint":false,"types":true,"tests":false}}' \
    install_ts v9.8.7 >"$work/ts-output"
  # A failed boundary proof must leave the saved configuration usable.
  boundaries='{"languages":["typescript"],"commit":false,"features":{"format":false,"lint":false,"types":false,"tests":false},"boundaries":["typescript"]}'
  if bash scripts/setup --yes --description Pending --tooling-policy "$boundaries" >"$work/ts-output" 2>&1; then
    echo "Reconfiguration accepted an unusable boundary checker" >&2
    exit 1
  fi
  grep -Fq 'cannot prove the cycle rule' "$work/ts-output"
  git diff --exit-code HEAD
  for file in package.json package-lock.json .dependency-cruiser.cjs .dependency-cruiser-known-violations.json .dependency-cruiser-rules.json; do
    [ ! -e "$file" ]
  done
  bash scripts/setup --yes >"$work/ts-output"
  git diff --exit-code HEAD
  if FAIL_TSC=yes bash scripts/setup --yes --tooling-policy "$policy" --capabilities \
      3>"$work/ts-status" >"$work/ts-output" 2>&1; then
    echo "Reconfiguration accepted a failing compiler" >&2
    exit 1
  fi
  grep -Fq 'typescript types' "$work/ts-output"
  grep -qx result=failed "$work/ts-status"
  if grep -qx installation=verified "$work/ts-status"; then exit 1; fi
  git diff --exit-code HEAD
  # First activation must remain retryable before the new ignore rules exist.
  check_concurrent_edit
  bash scripts/setup --yes --tooling-policy "$policy" >"$work/ts-output"
  {
    git diff --name-only HEAD
    git ls-files --others --exclude-standard
  } | LC_ALL=C sort >"$work/changed"
  bash .github/harness-files.sh --other <"$work/changed" >"$work/application"
  diff -u <(printf '%s\n' .gitignore package-lock.json package.json) "$work/application"
  bash .github/harness-files.sh <"$work/changed" | grep -Fxq tsconfig.json
  grep -Fq 'separate pull requests' "$work/ts-output"
  grep -Fq '.gitignore package-lock.json package.json' "$work/ts-output"
  grep -Fq 'before enabling' "$work/ts-output"
  git diff --cached --quiet

  # The project owns its extra ignore rules. Setup still owns the required ones.
  printf 'dist/\n' >> .gitignore
  cp .gitignore "$work/ignore-with-project"
  cp .github/harness-configured "$work/record-before-ignore"
  bash scripts/setup --verify >"$work/ts-output"
  bash scripts/setup --yes >"$work/ts-output"
  cmp "$work/ignore-with-project" .gitignore
  cmp "$work/record-before-ignore" .github/harness-configured
  grep -vxF 'node_modules/' "$work/ignore-with-project" >.gitignore
  for mode in --verify --yes; do
    if bash scripts/setup "$mode" >"$work/ts-output" 2>&1; then exit 1; fi
    grep -Fq '.gitignore' "$work/ts-output"
  done

  # Scanners can use an explicit base even when setup cannot classify the changes.
  cp "$work/ignore-with-project" .gitignore
  git remote set-head origin -d
  BASE_REF=main bash scripts/setup --yes --tooling-policy "$off" >"$work/ts-output"
  grep -Fq 'separate pull requests' "$work/ts-output"
  grep -Fq 'Cannot list files for the application pull request' "$work/ts-output"
  grep -Fq 'origin/HEAD' "$work/ts-output"

  # Unicode display names survive catalogue setup and switching the checks off.
  empty_clone unicode
  cd "$work/unicode"
  bash "$work/saved-setup" --legacy-prompts --new --yes --release v9.8.7 --name '東京' --description Demo \
    --pre-commit no --dependabot no --required-checks no --tooling-policy "$policy" >"$work/ts-output"
  grep -Fxq '# 東京' AGENTS.md
  node -e 'require("node:assert/strict").match(require("./package.json").name, /^[a-z0-9]+(-[a-z0-9]+)*$/)'
  bash scripts/setup --yes --tooling-policy "$off" >"$work/ts-output"
  grep -Fxq '# 東京' AGENTS.md
  [ ! -e package.json ]

  # A successful package command without a usable checker cannot prove a cycle rule.
  empty_clone tsboundary
  cd "$work/tsboundary"
  : > "$GH_LOG"
  policy=$boundaries
  if install_ts v9.8.7 >"$work/ts-output" 2>&1; then exit 1; fi
  grep -Fq 'cannot prove the cycle rule' "$work/ts-output"
  grep -qx result=failed "$work/ts-status"
  if git rev-parse --verify HEAD >/dev/null 2>&1 || grep -q dispatches "$GH_LOG"; then exit 1; fi
  refs=$(git ls-remote origin)
  [ -z "$refs" ]

  # A confirmed wizard plan can install tools on a machine with an empty cache.
  empty_clone tswizard
  cd "$work/tswizard"
  : > "$work/npm.log"
  install_wizard() {
    printf 'Demo\nCheck types.\n2\nnone\n2\n3\nnone\nA\nnone\nexample:high\nnone\n%s\n' "$1" |
      EXPECT_RETRIEVAL=yes bash "$work/saved-setup" --legacy-prompts --new --release v9.8.7 >"$work/ts-output" 2>&1
  }
  if install_wizard /quit; then exit 1; fi
  if without_managers install_wizard yes; then exit 1; fi
  grep -Fq 'Install npm' "$work/ts-output"
  [ -z "$(find . -mindepth 1 -maxdepth 1 ! -name .git)" ]
  [ ! -s "$work/npm.log" ]
  install_wizard yes
  grep -q 'download the selected tools' "$work/ts-output"
  grep -qx codex=example:high .github/reviewer-settings
  [ "$(cat "$work/npm.log")" = $'install\nci' ]
  bash scripts/setup --yes >"$work/ts-output"
  [ "$(cat "$work/npm.log")" = $'install\nci\nci' ]

  # A dependency update must fit in one PR, including when Tests uses the manifest.
  empty_clone pairs
  cd "$work/pairs"
  policy='{"languages":["python","typescript"],"commit":false,"features":{"format":true,"lint":true,"types":true,"tests":true}}'
  install_ts v9.8.7 >"$work/ts-output"
  pairs=$'pyproject.toml\nuv.lock\npackage.json\npackage-lock.json'
  configs=$'ruff.toml\npyrightconfig.json\neslint.config.js\ntsconfig.json\n.prettierrc.json'
  bash .github/harness-files.sh <<< "$pairs" | diff -u <(echo "$pairs") -
  bash .github/harness-files.sh <<< "$configs" | diff -u <(echo "$configs") -
  bash scripts/setup --yes --tooling-policy "${policy/\"tests\":true/\"tests\":false}" >"$work/ts-output"
  bash .github/harness-files.sh --other <<< "$pairs" | diff -u <(echo "$pairs") -
  bash .github/harness-files.sh <<< "$configs" | diff -u <(echo "$configs") -
)
[ "$?" = 0 ] || fail "selective TypeScript install, rerun or failure handling"


# Existing-project adoption uses the default branch and cannot honor a release pin.
(
  set -e
  empty_clone taggedadoption
  cd "$work/taggedadoption"
  git commit --allow-empty -qm existing
  before=$(git rev-parse HEAD)
  : > "$GH_LOG"
  if bash "$setup" --existing --release v9.8.7 --yes --push no >"$work/adopt-log" 2>&1; then
    echo "Accepted a release pin for adoption" >&2
    exit 1
  fi
  grep -Fq -- '--release' "$work/adopt-log"
  [ "$(git rev-parse HEAD)" = "$before" ] && [ "$(git branch --show-current)" = main ] &&
    [ -z "$(git status --porcelain)" ] && ! grep -q 'label create' "$GH_LOG"
)
[ "$?" = 0 ] || fail "an unsupported release pin reached existing-project adoption"

empty_clone unavailable
out=$(cd "$work/unavailable" && bash "$setup" --new --release v9.8.6 --yes 2>&1) && fail "accepted unavailable tag"
grep -q 'could not fetch' <<< "$out" && [ ! -e "$work/unavailable/AGENTS.md" ] ||
  fail "missing release reached project files or lacked a diagnosis"

out=$(GH_STUB_LABEL_ERROR=private-diagnostic new_project labelerror) && fail "ignored label creation failure"
if [[ "$out" = *private-diagnostic* ]] || ! grep -q 'label.*write access' <<< "$out"; then
  fail "label failure leaked diagnostics or lacked permission guidance"
fi
out=$(legacy_project optout --required-checks no --dependabot no --pre-commit no) || fail "declined pre-commit setup failed"
opt="$work/optout"
(cd "$opt" && bash scripts/check >/dev/null 2>&1) || fail "local checks rejected the saved pre-commit opt-out"
grep -qx 'pre_commit=no' "$opt/.github/harness-choices" &&
  [ "$(git -C "$opt" config --get core.hooksPath)" != .githooks ] ||
  fail "pre-commit opt-out was lost"

out=$(cd "$opt" && bash scripts/setup --yes 2>&1) || fail "pre-commit rerun failed"
grep -qx 'pre_commit=no' "$opt/.github/harness-choices" &&
  [ "$(git -C "$opt" config --get core.hooksPath)" != .githooks ] ||
  fail "rerun activated a declined hook"

out=$(legacy_project caps --required-checks no --dependabot no --pre-commit yes --capabilities 3>"$work/result") ||
  fail "capability run failed"
for row in 'schema=1' 'installation=verified' 'first_check=verified' 'pre_commit=verified' 'command_guardrails=pending' 'protected_files=pending' 'required_checks=disabled' 'dependabot=disabled' 'auto_merge=unsupported' 'result=success'; do
  [ "$(grep -cFx "$row" "$work/result")" = 1 ] || fail "missing or repeated $row"
done

# Count keys as well as values so a second, conflicting status cannot pass.
risk_pending() {
  [ "$(grep -c '^risk_assessment=' "$1")" = 1 ] && grep -qx 'risk_assessment=pending' "$1"
}
grep -q '^risk_assessment=' "$work/result" && fail "schema 1 changed"
out=$(legacy_project riskcaps --capabilities=2 3>"$work/risk") || fail "risk reporting failed"
grep -qx schema=2 "$work/risk" && grep -qx auto_merge=unsupported "$work/risk" &&
  risk_pending "$work/risk" && [ "$(tail -1 "$work/risk")" = result=success ] ||
  fail "missing, repeated or incorrect risk status"
sed '/^risk_assessment=/d' "$work/risk" > "$work/mutant"
risk_pending "$work/mutant" && fail "accepted a missing risk status"
sed 's/^risk_assessment=.*/risk_assessment=/' "$work/risk" > "$work/mutant"
risk_pending "$work/mutant" && fail "accepted an empty risk status"
for value in pending verified; do
  sed "/^risk_assessment=/a risk_assessment=$value" "$work/risk" > "$work/mutant"
  risk_pending "$work/mutant" && fail "accepted a duplicate risk status"
done

out=$(new_project enabledcaps --capabilities 3>"$work/enabled") || fail "enabled protections failed"
grep -qx 'required_checks=verified' "$work/enabled" && grep -qx 'dependabot=verified' "$work/enabled" ||
  fail "confirmed remote protections missing"

for flag in --command-guardrails --protected-files; do
  out=$(new_project "deny$flag" "$flag" no --capabilities 3>"$work/denied") && fail "silently changed mandatory enforcement"
  grep -qx "$(echo "${flag#--}" | tr - _)=unsupported" "$work/denied" &&
    grep -qx 'result=failed' "$work/denied" && [ ! -e "$work/deny$flag/AGENTS.md" ] || fail "missing safe refusal for $flag"
done

out=$(legacy_project active --pre-commit yes --dependabot no --required-checks no) || fail "hook setup failed"
out=$(cd "$work/active" && bash scripts/setup --yes --pre-commit no --capabilities 3>"$work/conflict" 2>&1) && fail "accepted false opt-out"
grep -qx 'pre_commit=unsupported' "$work/conflict" &&
  grep -qx 'pre_commit=yes' "$work/active/.github/harness-choices" &&
  [ "$(git -C "$work/active" config --get core.hooksPath)" = .githooks ] || fail "active hook lost or misreported"

empty_clone first
out=$(cd "$work/first" && printf 'Demo\nA demo app.\n3\nnone\n4\n1\nyes\n' |
  bash "$setup" --legacy-prompts --new --release v9.8.7 2>&1) || fail "first clone wizard failed: $out"
second="$work/second"
git clone -q "$GH_REMOTES/first.git" "$second" || exit 1
grep -qx 'pre_commit=yes' "$second/.github/harness-choices" &&
  [ -z "$(git -C "$second" config --get core.hooksPath)" ] || fail "expected a saved hook without local activation"
out=$(cd "$second" && printf 'yes\n' | bash scripts/setup 2>&1) ||
  fail "second clone could not accept saved choices: $out"
grep -qx 'pre_commit=yes' "$second/.github/harness-choices" &&
  [ "$(git -C "$second" config --get core.hooksPath)" = .githooks ] &&
  [ -x "$second/.githooks/pre-commit" ] && git -C "$second" diff --quiet HEAD ||
  fail "accepting saved choices in a second clone must activate pre-commit without changing tracked files"

out=$(legacy_project audit --pre-commit no --dependabot no --required-checks no) || fail "audit fixture failed"
out=$(cd "$work/audit" && bash scripts/setup --verify --capabilities --required-checks yes --dependabot yes 3>"$work/audit-result" 2>&1) &&
  fail "verification accepted overrides to saved protection choices"
grep -qx 'result=failed' "$work/audit-result" || fail "verification reported success for conflicting options"

out=$(GH_STUB_HEAD=wrong new_project mismatchcaps --capabilities 3>"$work/failed") && fail "accepted wrong Check"
grep -qx 'result=failed' "$work/failed" && grep -qx 'first_check=pending' "$work/failed" &&
  grep -qx 'installation=pending' "$work/failed" || fail "failed dispatch falsely verified"
out=$(new_project nochannel --capabilities 3>&-) && fail "missing descriptor accepted"
[ ! -e "$work/nochannel/AGENTS.md" ] || fail "missing channel left project changes"

out=$(cd "$opt" && bash scripts/setup --yes --pre-commit yes --capabilities 3>"$work/changed" 2>&1) ||
  fail "could not opt in on rerun"
grep -qx 'pre_commit=yes' "$opt/.github/harness-choices" &&
  grep -qx 'pre_commit=verified' "$work/changed" && grep -qx 'first_check=pending' "$work/changed" ||
  fail "rerun lost opt-in or reused stale Check evidence"
out=$(cd "$opt" && bash scripts/setup --verify --capabilities 3>"$work/current" 2>&1) ||
  fail "verification of saved choices failed"
cmp -s "$work/changed" "$work/current" || fail "read-only verification changed the capability record"

# Reviewer choices belong to the installed release and each selected agent.
(
  set -e -o pipefail
  trap 'echo "Reviewer setup regression at line $LINENO" >&2' ERR
  legacy_project reviewers --agents both --required-checks no --dependabot no >"$work/reviewer-output"
  cd "$work/reviewers"
  git show HEAD:.github/harness-choices | grep -x reviewers=1 >/dev/null
  printf 'codex=session\nclaude=session\n' > "$work/expected-reviewers"
  git show HEAD:.github/reviewer-settings | cmp - "$work/expected-reviewers"
  setup_reviewers() { bash scripts/setup "$@" >"$work/reviewer-output" 2>&1; }
  setup_reviewers --yes --reviewer claude=sample:high --reviewer codex=example:xhigh
  printf 'codex=example:xhigh\nclaude=sample:high\n' > "$work/expected-reviewers"
  cmp .github/reviewer-settings "$work/expected-reviewers"
  setup_reviewers --yes
  cmp .github/reviewer-settings "$work/expected-reviewers"
  if setup_reviewers --verify --reviewer claude=session; then exit 1; fi
  if setup_reviewers --yes --agents codex --name Changed; then exit 1; fi
  grep -q 'Reset to session' "$work/reviewer-output"
  grep -qx '# Demo' AGENTS.md
  cmp .github/reviewer-settings "$work/expected-reviewers"
  setup_reviewers --yes --reviewer claude=session
  setup_reviewers --yes --agents codex
  printf 'codex=example:xhigh\n' | cmp - .github/reviewer-settings
  setup_reviewers --yes --agents both
  printf 'codex=example:xhigh\nclaude=session\n' | cmp - .github/reviewer-settings
  setup_reviewers --verify
)
[ "$?" = 0 ] || fail "reviewer choices across release installation and reruns"

# Reject invalid reviewer choices before writing files or publishing a changed plan.
out=$(legacy_project badreviewer --agents claude --reviewer codex=session) &&
  fail "accepted a reviewer for an unselected agent"
grep -qi 'reviewer' <<< "$out" && [ ! -e "$work/badreviewer/AGENTS.md" ] ||
  fail "invalid reviewer reached project files or lacked a diagnosis"
empty_clone changedreviewer
(
  set -e
  cd "$work/changedreviewer"
  mkdir -p .git/hooks
  cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
echo codex=session > .github/reviewer-settings && git add .github/reviewer-settings
HOOK
  chmod +x .git/hooks/pre-commit
  : > "$GH_LOG"
  if bash "$setup" --legacy-prompts --new --release v9.8.7 --yes --agents codex --reviewer codex=sample:high \
      --description Demo --pre-commit no --required-checks no >"$work/reviewer-output" 2>&1; then exit 1; fi
  grep -q 'reviewer-settings' "$work/reviewer-output"
  git show HEAD:.github/reviewer-settings | grep -qx codex=session
  if grep -q dispatches "$GH_LOG"; then exit 1; fi
  refs=$(git ls-remote origin)
  [ -z "$refs" ]
)
[ "$?" = 0 ] || fail "changed reviewer choice reached push or lacked a diagnosis"

# Verify saved choices before applying any edits, including a valid-looking replacement.
(
  set -e -o pipefail
  trap 'echo "Saved reviewer regression at line $LINENO" >&2' ERR
  legacy_project fixed --agents claude --reviewer claude=sample:high --required-checks no >"$work/reviewer-output"
  cd "$work/fixed"
  git show HEAD:.github/reviewer-settings | grep -x claude=sample:high >/dev/null
  echo claude=session > .github/reviewer-settings
  for issue in changed missing unmarked; do
    case "$issue" in
      missing) rm .github/reviewer-settings ;;
      unmarked)
        git show HEAD:.github/harness-choices | sed '/^reviewer/d' > .github/harness-choices ;;
    esac
    for action in --verify --yes; do
      if bash scripts/setup "$action" >"$work/reviewer-output" 2>&1; then exit 1; fi
      grep -q 'reviewer-settings' "$work/reviewer-output"
    done
    if [ "$issue" = changed ]; then grep -qx claude=session .github/reviewer-settings
    else [ ! -e .github/reviewer-settings ]; fi
  done
  # A release that never recorded reviewers inherits the session on its next setup.
  git commit -qam "Fixture without reviewer settings"
  bash scripts/setup --yes >"$work/reviewer-output" 2>&1
  grep -qx reviewers=1 .github/harness-choices
  printf 'claude=session\n' | cmp - .github/reviewer-settings
)
[ "$?" = 0 ] || fail "verification, repair or migration of saved reviewers"

check_ignored_file() {
  local record=$1 clone="missing-${1//\//-}" out
  shift
  empty_clone "$clone"
  mkdir -p "$work/$clone/.git/info" || exit 1
  echo "$record" >> "$work/$clone/.git/info/exclude" || exit 1
  : > "$GH_LOG"
  out=$(cd "$work/$clone" && bash "$setup" --new --release v9.8.7 --yes --required-checks no "$@" 2>&1) &&
    fail "setup accepted a commit without $record"
  grep -Fq "$record" <<< "$out" && ! grep -q 'dispatches' "$GH_LOG" &&
    [ -z "$(git -C "$work/$clone" ls-remote origin)" ] || fail "ignored $record reached push or lacked diagnosis"
}
for record in .github/harness-version .github/workflows/check.yml .github/harness-config.json \
    .harness/scripts/setup .harness/package.cjs .harness/manifest.json \
    .harness/lib/{door,door-event,door-snapshot,door-review,reviewer}.cjs; do
  check_ignored_file "$record"
done
for record in scripts/setup .github/door.cjs .github/door-event.cjs .github/door-snapshot.cjs .github/door-review.cjs \
    .github/door.test.cjs .github/door-snapshot.test.cjs .github/door.test.sh \
    .github/reviewer.cjs .github/reviewer-settings; do
  check_ignored_file "$record" --legacy-prompts
done
empty_clone duplicate
out=$(cd "$work/duplicate" && bash "$setup" --new --release v9.8.6 --release v9.8.7 --yes --required-checks no 2>&1) &&
  fail "another release flag replaced the download tag"
grep -q 'one release tag' <<< "$out" && [ ! -e "$work/duplicate/AGENTS.md" ] ||
  fail "ambiguous release reached project files or lacked guidance"

out=$(cd "$work" && bash "$setup" --existing --pre-commit no --yes 2>&1) && fail "release option reached adoption"
grep -q 'release installations' <<< "$out" || fail "adoption did not reject release-only options"

out=$(legacy_project retained --required-checks no --dependabot yes) || fail "remote fixture failed"
out=$(cd "$work/retained" && bash scripts/setup --yes --dependabot no --capabilities 3>"$work/remote" 2>&1) ||
  fail "declining further remote changes failed"
grep -qx 'dependabot=disabled' "$work/remote" && grep -qx 'dependabot_observed=on' "$work/remote" &&
  grep -qx 'required_checks_observed=unknown' "$work/remote" || fail "disabled setup obscured retained protection"

# --- Refusals -------------------------------------------------------------------
empty_clone occupied
echo keep > "$work/occupied/.draft"
: > "$GH_LOG"
out=$(cd "$work/occupied" && bash "$setup" --new --release v9.8.7 --yes 2>&1) &&
  fail "accepted a clone containing a hidden file"
[ ! -s "$GH_LOG" ] && [ "$(cat "$work/occupied/.draft")" = keep ] || fail "changed the occupied clone"
git clone -q --bare "$template" "$GH_REMOTES/source.git" && git clone -q "$GH_REMOTES/source.git" "$work/source" || exit 1
out=$(cd "$work/source" && bash "$setup" --yes 2>&1) && fail "reconfigured the release source as a project"
[ ! -s "$GH_LOG" ] || fail "contacted GitHub outside an installed project"

empty_clone redirected
: > "$GH_LOG"
out=$(cd "$work/redirected" && GH_REPO=elsewhere/example bash "$setup" --new --release v9.8.7 --yes 2>&1) &&
  fail "accepted an ambiguous GitHub target"
[ ! -s "$GH_LOG" ] && [ ! -e "$work/redirected/AGENTS.md" ] || fail "configured a redirected target"
# --- From scratch ----------------------------------------------------------------

: > "$GH_LOG"
out=$(legacy_project demo) || fail "setup --new exited non-zero: $out"
echo "$out" | grep -q '/hooks' && echo "$out" | grep -q 'git status and gh pr merge --help' || fail "missing trust and verification instructions"
grep -q 'scanner-noise' <<< "$out" && fail "success leaked scanner output"
for step in 'Get-Location' 'Join-Path $HOME' 'git worktree list --porcelain' 'Set-Location -LiteralPath' '$env:CODEX_HOME =' 'Blocked by the project guardrail: merging a pull request'; do
  grep -qF "$step" <<< "$out" || fail "missing Orca owner step: $step"
done
[ "$(grep -c 'actions/workflows/check.yml/dispatches' "$GH_LOG")" = 1 ] &&
  grep -q 'actions/runs/155/attempts/1/jobs' "$GH_LOG" &&
  grep -q 'Check run 155 passed' <<< "$out" || fail "missing exact Check dispatch or result"
grep -Fq 'https://github.com/fixture/demo/actions/runs/155' <<< "$out" || fail "missing first Check link"
cp "$GH_LOG" "$work/gh.dependabot.log"
repo="$work/demo"
check_edit_rules "$repo"
for rule in pull_request non_fast_forward deletion required_status_checks; do
  grep -q "\"type\": \"$rule\"" "$GH_LOG.rules" || fail "missing default branch rule $rule"
done
[ ! -e "$repo/only-on-main" ] || fail "installed main instead of the release"
grep -q "^repo create" "$GH_LOG" && fail "setup tried to create a repository"
[ "$(git -C "$repo" rev-list --count HEAD)" = 1 ] || fail "initial push included upstream history"
grep -qx 'release=v9.8.7' "$repo/.github/harness-choices" &&
  grep -qx 'source=lerejbox/project-harness' "$repo/.github/harness-choices" || fail "release provenance missing"
[ "$(sed -n 1p "$repo/AGENTS.md")" = "# Demo" ] || fail "AGENTS.md title is not the project name: $(sed -n 1p "$repo/AGENTS.md")"
[ "$(sed -n 3p "$repo/AGENTS.md")" = "A demo app." ] || fail "AGENTS.md line 3 is not the description: $(sed -n 3p "$repo/AGENTS.md")"
[ "$(git -C "$repo" config core.hooksPath)" = ".githooks" ] || fail "setup did not turn the commit hooks on"
for label in feature maintenance research harness; do
  grep -qx "label create $label --force" "$GH_LOG" || fail "setup did not create the $label label with --force"
done
grep -q "^api -X POST repos/{owner}/{repo}/rulesets" "$GH_LOG" || fail "setup did not add the required-checks ruleset"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "setup left uncommitted changes: $(git -C "$repo" status --porcelain)"
[ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse origin/main)" ] || fail "setup did not push its commit to main"
[ "$(cat "$repo/.github/harness-version")" = "$(git -C "$template" rev-parse v9.8.7)" ] \
  || fail ".github/harness-version does not hold the template commit"

[ "$(git -C "$repo" log -1 --format=%s)" = "Configure project-harness" ] || fail "setup's commit is not \"Configure project-harness\""
# Once on, the ruleset blocks pushes to the default branch, so the push must come first.
grep -qx "ruleset added after the push" "$GH_LOG" || fail "setup added the ruleset before pushing its commit"

# Failed lookups explain which setting to check without forwarding GitHub diagnostics.
for request in 'label list' '.default_branch' 'rulesets --paginate'; do
  case "$request" in
    'label list') option=--verify; hint='list.*labels' ;;
    '.default_branch') option=--yes; hint='default branch' ;;
    *) option=--yes; hint='Branch protection incomplete' ;;
  esac
  out=$(cd "$repo" && GH_STUB_FAIL_AT="$request" bash scripts/setup "$option" 2>&1) &&
    fail "setup ignored the failed $request request"
  if [[ "$out" = *private-diagnostic* ]] || ! grep -qi "$hint" <<< "$out"; then
    fail "$request needs redacted guidance"
  fi
done

[ ! -e "$GH_LOG.policy" ] || fail "setup changed Actions policy in a private repo"
touch "$GH_REMOTES"/{publicdemo,refusedpolicy,later}.public
out=$(legacy_project publicdemo) || fail "public setup failed: $out"
grep -qF '"include":[".github/workflows/harness.yml"],"exclude":[]' "$GH_LOG.policy" &&
  grep -qF '"allowed_events":["pull_request_target"]' "$GH_LOG.policy" &&
  grep -q Harness "$GH_LOG.rules" || fail "public repo needs scoped Harness policy and both checks"
: > "$GH_LOG"
out=$(GH_STUB_POLICY=1 new_project refusedpolicy) && fail "policy refusal returned success: $out"
echo "$out" | grep -q 'Settings > Actions' && echo "$out" | grep -q 'add Harness' &&
  ! grep -q 'POST .*/rulesets' "$GH_LOG" || fail "policy refused without safe manual recovery: $out"
: > "$GH_LOG"
out=$(cd "$work/publicdemo" && bash scripts/setup --yes 2>&1) || fail "existing policy: $out"
grep -q 'POST .*/actions/policies' "$GH_LOG" && fail "duplicated existing event policy"
if command -v jq >/dev/null 2>&1; then
  out=$(cd "$work/publicdemo" && GH_STUB_WORKFLOW=deploy.yml bash scripts/setup --yes 2>&1) || fail "unrelated policy blocked Harness: $out"
  grep -q 'actions/policies/43' "$GH_LOG" || fail "second policy was not inspected"
  out=$(cd "$work/publicdemo" && GH_STUB_WORKFLOW='*.yml' bash scripts/setup --yes 2>&1) && fail "ignored ambiguous workflow scope"
  echo "$out" | grep -q 'Review existing event policy 43' || fail "missing overlap diagnostic"
  grep -qE '(POST|PUT|PATCH|DELETE) .*/actions/policies' "$GH_LOG" && fail "changed existing policies"
fi
out=$(cd "$work/publicdemo" && GH_STUB_EVENT=review bash scripts/setup --yes 2>&1) && fail "accepted conflicting policy"
grep -q 'POST .*/actions/policies' "$GH_LOG" && fail "overrode conflicting policy"
out=$(GH_STUB_POST=refused new_project norules) && fail "ruleset refusal returned success"
[ "$(git -C "$work/norules" branch --show-current)" = dev ] &&
  grep -q 'ruleset permissions' <<< "$out" && [[ "$out" != *private-diagnostic* ]] ||
  fail "refused ruleset creation did not leave a redacted warning and dev checkout"
out=$(GH_STUB_ACTIVE=false new_project inactive) && fail "accepted inactive ruleset after creation"
: > "$GH_LOG"
out=$(legacy_project later --required-checks no) || fail "opt-out: $out"
grep -qE 'actions/policies|rulesets' "$GH_LOG" && fail "changed protections without consent"
out=$(cd "$work/later" && bash scripts/setup --required-checks yes --yes 2>&1) || fail "later adoption: $out"
grep -q 'POST .*/actions/policies' "$GH_LOG" || fail "later adoption skipped public policy"
out=$(cd "$repo" && GH_STUB_RULES="check:Check check:Harness" bash scripts/setup --yes 2>&1) && fail "accepted incomplete same-name ruleset"
echo "$out" | grep -q 'incomplete' || fail "did not explain incomplete protection: $out"

out=$(GH_STUB_HEAD=wrong new_project wronghead) && fail "accepted Check on another commit"
grep -q 'Check run 155' <<< "$out" || fail "did not name the mismatched run"
cp "$repo/.github/harness-choices" "$work/saved"
grep -v '^required_checks=' "$work/saved" > "$repo/.github/harness-choices"
: > "$GH_LOG"
out=$(cd "$repo" && bash scripts/setup --yes 2>&1) && fail "defaulted a missing protection choice"
grep -q 'Restore required_checks' <<< "$out" && [ ! -s "$GH_LOG" ] ||
  fail "incomplete saved choices reached GitHub or lacked recovery guidance"
cp "$work/saved" "$repo/.github/harness-choices"
# Agent-specific skills must survive verification and a refresh of harness skills.
mkdir -p "$repo/.claude/skills/local-claude" "$repo/.agents/skills/local-codex"
echo 'Claude only' > "$repo/.claude/skills/local-claude/SKILL.md"
echo 'Codex only' > "$repo/.agents/skills/local-codex/SKILL.md"
echo 'drift' >> "$repo/.claude/skills/implement/SKILL.md"
out=$(cd "$repo" && bash scripts/check 2>&1) && fail "check accepted drift in a harness skill"
echo "$out" | grep -q 'implement' || fail "missing drift diagnosis: $out"
out=$(cd "$repo" && bash scripts/check --sync-skills 2>&1) || fail "cannot refresh owned skills: $out"
grep -qx 'Claude only' "$repo/.claude/skills/local-claude/SKILL.md" &&
  grep -qx 'Codex only' "$repo/.agents/skills/local-codex/SKILL.md" &&
  [ ! -e "$repo/.claude/skills/local-codex" ] && [ ! -e "$repo/.agents/skills/local-claude" ] ||
  fail "sync modified project-specific skills"

out=$(SCAN_EXIT=1 legacy_project scanerror) && fail "scanner failure allowed the initial push"
grep -q 'pre-commit' <<< "$out" && ! grep -q 'scanner-noise' <<< "$out" &&
  [ -z "$(git -C "$work/scanerror" ls-remote origin)" ] || fail "scanner failure was noisy or not actionable"
# The same answers give the same files.
out=$(legacy_project demo-again) || fail "second setup --new exited non-zero: $out"
[ "$(git -C "$work/demo-again" rev-parse "HEAD^{tree}")" = "$(git -C "$repo" rev-parse "HEAD^{tree}")" ] \
  || fail "two projects set up with the same answers differ: $(git -C "$work" diff --no-index --stat demo demo-again 2>&1 | tail -3)"

# Dependabot alerts and security updates are turned on once the repo exists, and --verify reports them.
grep -qx "api -X PUT repos/{owner}/{repo}/vulnerability-alerts" "$work/gh.dependabot.log" \
  && grep -qx "api -X PUT repos/{owner}/{repo}/automated-security-fixes" "$work/gh.dependabot.log" \
  || fail "setup did not turn on Dependabot alerts and security updates; gh calls: $(cat "$work/gh.dependabot.log")"
[ "$(grep -n "^empty clone demo" "$work/gh.dependabot.log" | cut -d: -f1)" -lt "$(grep -n "vulnerability-alerts" "$work/gh.dependabot.log" | head -1 | cut -d: -f1)" ] \
  || fail "setup turned on Dependabot before the clone existed"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) || fail "setup --verify failed with Dependabot on: $out"
echo "$out" | grep -q "Dependabot alerts and security updates: on" || fail "setup --verify did not report Dependabot on: $out"
: > "$GH_LOG"
out=$(legacy_project nodependabot --dependabot no) || fail "setup --dependabot no exited non-zero: $out"
grep -q -- "-X PUT" "$GH_LOG" && fail "setup --dependabot no turned Dependabot on"
echo "$out" | grep -q "Dependabot alerts and security updates: off" || fail "setup --dependabot no did not report Dependabot off: $out"
# A rerun keeps what the repo has now.
: > "$GH_LOG"
(cd "$work/nodependabot" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "rerunning setup with Dependabot off failed"
grep -q -- "-X PUT" "$GH_LOG" && fail "rerunning setup with --yes turned on the Dependabot the repo has off"
out=$(GH_STUB_DEPENDABOT=refused new_project privateerror --required-checks no) || fail "refused optional setting stopped setup"
if [[ "$out" = *private-diagnostic* ]] || ! grep -q 'could not read the Dependabot settings.*admin' <<< "$out"; then
  fail "Dependabot disclosed a private response or lost recovery guidance"
fi
# A refused write keeps setup usable.
out=$(GH_STUB_DEPENDABOT=refused legacy_project nodependabotrights) || fail "setup failed when GitHub refused Dependabot: $out"
echo "$out" | grep -q "refused to change vulnerability-alerts.*admin" || fail "setup did not show GitHub's refusal of Dependabot: $out"
echo "$out" | grep -q "^Done" || fail "setup did not finish after GitHub refused Dependabot: $out"
# The first PUT can succeed even if the second fails.
out=$(GH_STUB_DEPENDABOT=partial new_project alertsonly) || fail "setup failed after enabling alerts: $out"
echo "$out" | grep -q "Dependabot alerts: on. Security updates: off" || fail "setup misreported partial protection: $out"
# A refused read is reported as unread with recovery guidance, never as off, and a rerun leaves both settings alone.
out=$(cd "$work/nodependabot" && GH_STUB_DEPENDABOT=unreadable bash scripts/setup --verify 2>&1)
echo "$out" | grep -q "could not read the Dependabot settings.*admin" \
  || fail "setup --verify did not say it could not read the Dependabot settings, with recovery guidance: $out"
echo "$out" | grep -q "Dependabot alerts and security updates: off" && fail "setup --verify reported a refused read as Dependabot off: $out"
: > "$GH_LOG"
(cd "$work/nodependabot" && GH_STUB_DEPENDABOT=unreadable bash scripts/setup --yes >/dev/null 2>&1 </dev/null) \
  || fail "rerunning setup when GitHub refused the Dependabot read failed"
grep -Eq 'api -X (PUT|DELETE) .*/(vulnerability-alerts|automated-security-fixes)' "$GH_LOG" && fail "setup changed unreadable Dependabot settings"

# Declining setup leaves existing protections in place.
: > "$GH_LOG"
out=$(cd "$repo" && bash scripts/setup --yes --dependabot no 2>&1) || fail "declining Dependabot failed: $out"
grep -Eq 'api -X (PUT|DELETE) .*/(vulnerability-alerts|automated-security-fixes)' "$GH_LOG" && fail "declining Dependabot changed existing protections"
echo "$out" | grep -q "Dependabot alerts and security updates: on" || fail "declining Dependabot disabled protection"
echo "$out" | grep -q "Settings" || fail "setup did not show where to disable Dependabot with approval"
bash "$setup" --help | grep -q -- "--dependabot yes|no" || fail "setup --help does not list --dependabot"

# A missing prerequisite stops setup before it creates anything.
: > "$GH_LOG"
out=$(GH_STUB_AUTH=1 new_project nologin) && fail "setup went ahead with gh signed out"
echo "$out" | grep -q "gh auth login" || fail "setup did not say to run gh auth login: $out"
grep -q "^repo create" "$GH_LOG" && fail "setup created a repo with a prerequisite missing"
out=$(GH_STUB_VERSION=2.80.0 new_project oldgh) && fail "setup went ahead with gh 2.80.0"
echo "$out" | grep -q "2.94" || fail "setup did not name the gh version it needs: $out"
# The Claude Code minimum includes the patch version.
out=$(CLAUDE_STUB_VERSION=2.2.0 new_project newclaude) || fail "setup refused Claude Code 2.2.0: $out"
# Either supported agent is sufficient. With neither, setup names both.
# Each case runs on this PATH with the real claude and codex hidden, and the stubs it is given.
bare_path=$(printf '%s\n' "$PATH" | tr ':' '\n' | while IFS= read -r dir; do
  [ "$dir" = "$bin" ] && continue
  for name in claude claude.exe codex codex.exe; do [ -e "$dir/$name" ] && continue 2; done
  printf '%s:' "$dir"
done)
mkdir -p "$work/no-agent" "$work/codex" || exit 1
for tool in gh "${tools[@]}"; do cp "$bin/$tool" "$work/no-agent/" || exit 1; done
(cd "$work" && PATH="$work/no-agent:$bare_path" offline_tools "$work/no-agent" gh "${tools[@]}") || exit 1
printf '#!/usr/bin/env bash\necho "codex-cli 0.177.4"\n' > "$work/codex/codex" || exit 1
chmod +x "$work/codex/codex" || exit 1
(cd "$work" && PATH="$work/no-agent:$work/codex:$bare_path" offline_tools "$work/codex" codex) || exit 1
out=$(PATH="$work/no-agent:$work/codex:$bare_path" new_project codexonly) || fail "setup refused Codex without Claude Code: $out"
out=$(PATH="$work/no-agent:$bare_path" new_project noagent) && fail "setup went ahead with neither Claude Code nor Codex"
echo "$out" | grep -q "Claude Code 2.1.333 or later, or Codex" || fail "setup did not name both agents when neither is installed: $out"
out=$(PATH="$bin:$bare_path" CLAUDE_STUB_VERSION=2.1.332 new_project oldclaude) && fail "setup went ahead with Claude Code 2.1.332"
echo "$out" | grep -q "Claude Code 2.1.333 or later (you have 2.1.332)" || fail "setup did not name the Claude Code version it needs: $out"
# An eligible Codex can run reviews even if an outdated Claude is also installed.
out=$(PATH="$bin:$work/codex:$bare_path" CLAUDE_STUB_VERSION=2.1.332 new_project oldclaudecodex) || fail "old Claude hid usable Codex: $out"
echo "$out" | grep -q 'Use Codex' || fail "setup did not warn about outdated Claude"

# Codex-only projects keep the same protected skill copies on a rerun.
: > "$GH_LOG"
out=$(PATH="$work/no-agent:$work/codex:$bare_path" legacy_project selected --agents codex --skills retro --required-checks no) ||
  fail "explicit Codex setup failed: $out"
selected="$work/selected"
out=$(cd "$selected" && PATH="$work/no-agent:$work/codex:$bare_path" bash scripts/setup --yes 2>&1) ||
  fail "saved choices were not reusable: $out"
grep -qx 'agents=codex' "$selected/.github/harness-choices" &&
  grep -qx 'skills=retro' "$selected/.github/harness-choices" &&
  [ -f "$selected/.agents/skills/retro/SKILL.md" ] &&
  [ ! -d "$selected/.agents/skills/grill" ] && [ ! -d "$selected/.agents/skills/maintain" ] &&
  diff -qr "$selected/.agents/skills" "$selected/.claude/skills" || fail "wrong skill set"
[ "$(grep -c dispatches "$GH_LOG")" = 1 ] && ! grep -q 'rulesets' "$GH_LOG" ||
  fail "rerun dispatched Check again or lost the protection opt-out"
grep -q '/hooks' <<< "$out" && ! grep -q 'Claude Code: review' <<< "$out" ||
  fail "wrong trust guidance for Codex"

# Required skills and their references come from the same source for both agents.
(
  set -e
  for selection in none grill,maintain; do
    clone="skills-$selection"
    legacy_project "$clone" --agents both --skills "$selection" --required-checks no --dependabot no >"$work/skills-output"
    cd "$work/$clone"
    expected=(fast-path implement release retro standards-review update writing-for-agents)
    [ "$selection" = none ] || expected+=(grill maintain)
    for root in .agents/skills .claude/skills; do
      git ls-tree --name-only HEAD:"$root" | diff -u <(printf '%s\n' "${expected[@]}" | LC_ALL=C sort) -
      for skill in "${expected[@]}"; do
        diff -qr "$template/.agents/skills/$skill" "$root/$skill"
      done
    done
  done
)
[ "$?" = 0 ] || fail "the installed skills and references differ from the selected release"

# Missing references can leave both skill directories identical.
(
  set -e
  cd "$work/skills-none"
  for root in .agents/skills .claude/skills; do
    mv "$root/implement/TDD.md" "$work/$(dirname "$root")-TDD.md"
  done
  diff -qr .agents/skills .claude/skills
  if bash scripts/setup --verify >"$work/skills-output" 2>&1; then exit 1; fi
  grep -Fq '.agents/skills/implement/TDD.md' "$work/skills-output"
  grep -Fq '.claude/skills/implement/TDD.md' "$work/skills-output"
)
[ "$?" = 0 ] || fail "verification missed the removed implementation references"

# A normal rerun leaves a modified Claude copy for review.
(
  set -e
  cd "$work/skills-grill,maintain"
  copy=.claude/skills/maintain/DEEPENING.md
  echo 'Local guidance' >> "$copy"
  cp "$copy" "$work/edited-skill"
  if bash scripts/setup --yes >"$work/skills-output" 2>&1; then exit 1; fi
  grep -Fq "$copy" "$work/skills-output"
  cmp "$work/edited-skill" "$copy"
  cmp "$template/.agents/skills/maintain/DEEPENING.md" .agents/skills/maintain/DEEPENING.md
)
[ "$?" = 0 ] || fail "a setup rerun replaced or accepted an edited Claude skill"

# Invalid skill selections leave both clone and origin empty.
(
  set -e
  empty_clone badskills
  cd "$work/badskills"
  for selection in implement none,retro grill,unknown; do
    if bash "$setup" --new --release v9.8.7 --yes --skills "$selection" >"$work/skills-output" 2>&1; then exit 1; fi
    grep -Fq 'grill, retro, maintain or none' "$work/skills-output"
    files=$(find . -mindepth 1 -maxdepth 1 ! -name .git)
    refs=$(git ls-remote origin)
    [ -z "$files$refs" ]
  done
)
[ "$?" = 0 ] || fail "accepted an invalid skill selection or left a partial install"

# A refused ruleset (a private repo on a free plan) fails setup without a write.
: > "$GH_LOG"
out=$(GH_STUB_RULESET=refused legacy_project freeplan) && fail "reported success after refused ruleset: $out"
echo "$out" | grep -qi "paid plan" || fail "setup did not explain the refused ruleset: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "setup asked for a ruleset after GitHub refused to list them"

# With no --description, AGENTS.md keeps its placeholder: setup warns, and --verify fails until it is replaced.
out=$(legacy_project nodesc --description "") || fail "setup --new with no description exited non-zero: $out"
echo "$out" | grep -q "AGENTS.md line 3" || fail "setup did not warn that AGENTS.md still has its placeholder description: $out"
out=$(cd "$work/nodesc" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with the placeholder description in AGENTS.md"
echo "$out" | grep -q "AGENTS.md line 3" || fail "setup --verify did not name the placeholder in AGENTS.md: $out"

# The wizard waits for confirmation before writing files or changing GitHub.
: > "$GH_LOG"
empty_clone typed
typed_setup() {
  (cd "$work/typed" && printf 'Typed Project\nTyped at the prompt.\n3\nnone\n4\nnone\n%s\n' "$1" |
    bash "$setup" --legacy-prompts --new --release v9.8.7 2>&1)
}
out=$(typed_setup /quit)
[ "$?" = 2 ] && grep -q 'Cancelled. No changes made.' <<< "$out" || fail "wizard did not cancel at confirmation: $out"
[ -z "$(find "$work/typed" -mindepth 1 -maxdepth 1 ! -name .git -print)" ] &&
  [ -z "$(git -C "$work/typed" ls-remote origin)" ] || fail "wizard changed the clone or origin on cancellation"
grep -Eq '^label create|^repo |dispatches| -X (POST|PUT|PATCH|DELETE)' "$GH_LOG" && fail "wizard changed GitHub before confirmation"
out=$(typed_setup yes) \
  || fail "setup with typed answers exited non-zero: $out"
grep -q 'Review your choices' <<< "$out" && grep -q 'Claude Code and Codex' <<< "$out" ||
  fail "wizard did not show the plan for both agents"
for setting in agents=both skills=none pre_commit=no required_checks=no dependabot=no; do
  grep -qx "$setting" "$work/typed/.github/harness-choices" || fail "wizard lost $setting"
done
grep -q "^repo create" "$GH_LOG" && fail "typed setup tried to create a repository"
for label in one-way-door two-way-door; do
  grep -qx "label create $label --force" "$GH_LOG" || fail "manual merging lost the $label label"
done
[ "$(sed -n 1p "$work/typed/AGENTS.md")" = "# Typed Project" ] || fail "typed project name did not reach AGENTS.md"
for line in 'Verified — installation, first Check' 'Disabled setup management — pre-commit' \
    'Pending — risk assessment' 'Unsupported — auto-merge' 'Keep Codex supervised' '/hooks' 'bash scripts/setup --verify'; do
  grep -Fq "$line" <<< "$out" || fail "missing wizard result: $line"
done
grep -Fq 'Manual configuration for every worktree' <<< "$out" && fail "wizard printed the full trust manual"

# A saved installation opens on the summary. Accepting it keeps the project untouched.
out=$(cd "$work/typed" && printf 'yes\n' | bash scripts/setup 2>&1) ||
  fail "wizard did not accept saved choices: $out"
grep -q 'saved choices' <<< "$out" && grep -q 'Typed at the prompt.' <<< "$out" &&
  grep -q 'yes to apply' <<< "$out" || fail "saved wizard did not open on the summary"
grep -Fq 'first Check (unconfirmed this run)' <<< "$out" || fail "rerun did not distinguish earlier Check evidence"
[ -z "$(git -C "$work/typed" status --porcelain)" ] || fail "accepting saved choices changed files"
[ "$(grep -c 'check.yml/dispatches' "$GH_LOG")" = 1 ] || fail "saved wizard dispatched again"

# Failing to create labels must leave one usable set of choices and check files.
(
  set -e
  cd "$work/typed"
  policy='{"languages":[],"commit":true,"features":{"format":false,"lint":false,"types":false,"tests":false}}'
  if GH_STUB_LABEL_ERROR=temporary bash scripts/setup --yes --pre-commit yes --tooling-policy "$policy" \
      --description Pending --one-way-doors 'Deliver payments' >"$work/labels" 2>&1; then exit 1; fi
  grep -Fq 'Cannot create the feature label' "$work/labels"
  test -z "$(git config --get core.hooksPath)"
  git diff --exit-code HEAD
  test -z "$(git status --porcelain)"
  bash scripts/setup --yes >"$work/labels"
  test -z "$(git status --porcelain)"
)
[ "$?" = 0 ] || fail "failed label creation left incomplete check settings or blocked a saved retry"

# Accepting a saved wizard needs no more input even if a door contains a semicolon.
typed_doors="$work/typed/docs/agents/one-way-doors.md"
printf '%s\n' '# Notifications' '- Deploy; notify customers' '  - Include the migration notes' > "$work/typed-original" || exit 1
cp "$work/typed-original" "$typed_doors" || exit 1
out=$(cd "$work/typed" && printf 'yes\n' | bash scripts/setup 2>&1) ||
  fail "saved wizard asked for another answer after confirmation: $out"
grep -Eq 'One-way doors[[:space:]]+Keep docs/agents/one-way-doors\.md' <<< "$out" ||
  fail "saved wizard did not show the door document it would keep: $out"
cmp -s "$work/typed-original" "$typed_doors" || fail "saved wizard rewrote a hand-edited door"

# Another writer can change the project description while confirmation is pending.
(
  set -e
  cd "$work/typed"
  confirm() {
    for attempt in {1..200}; do
      if grep -Fq 'yes to apply' "$work/confirm" 2>/dev/null; then
        sed '3s/.*/Updated while reviewing choices./' AGENTS.md >"$work/edited" &&
          cp "$work/edited" AGENTS.md || return 1
        echo yes
        return
      fi
      sleep 0.1
    done
    echo /quit
  }
  if confirm | bash scripts/setup >"$work/confirm" 2>&1; then exit 1; fi
  grep -Fq 'AGENTS.md changed during setup' "$work/confirm"
  grep -Fxq 'Updated while reviewing choices.' AGENTS.md
)
[ "$?" = 0 ] || fail "saved wizard did not stop and preserve a concurrent project description"

# --- Rerunning setup to change a choice -------------------------------------------

# Nothing to change: no files to review, and the ruleset setup added is not asked for again.
: > "$GH_LOG"
out=$(cd "$repo" && bash scripts/setup --yes 2>&1 </dev/null) || fail "rerunning setup with nothing to change failed: $out"
echo "$out" | grep -q "Changed files" && fail "rerunning setup with nothing to change said files changed: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "rerunning setup asked again for the ruleset it already added"
# A ruleset under another name that already requires Check and Harness is enough.
grep -vx "demo-again" "$GH_REMOTES/rulesets" > "$work/rulesets"; cp "$work/rulesets" "$GH_REMOTES/rulesets"
: > "$GH_LOG"
out=$(cd "$work/demo-again" && GH_STUB_RULES="deletion non_fast_forward pull_request check:Check check:Harness" bash scripts/setup --yes 2>&1 </dev/null) \
  || fail "rerunning setup with an equivalent ruleset failed: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "setup asked for a ruleset when one under another name already requires Check and Harness"
# Rerunning on a free plan does not ask again for the refused ruleset.
: > "$GH_LOG"
out=$(cd "$work/freeplan" && GH_STUB_RULESET=refused bash scripts/setup --yes 2>&1 </dev/null) && fail "reported success on free plan: $out"
grep -q "^api -X POST" "$GH_LOG" && fail "rerunning setup on a free plan asked again for the refused ruleset"
echo "$out" | grep -q "paid plan" || fail "missing manual recovery guidance: $out"

out=$(cd "$repo" && bash scripts/setup --auto-merge yes --yes 2>&1) && fail "enabled automatic merging without independent assessment"
grep -q 'independent risk assessment' <<< "$out" &&
  [ ! -e "$repo/.github/workflows/auto-merge.yml" ] && [ -f "$repo/.github/optional/auto-merge.yml" ] ||
  fail "unsafe auto-merge request did not stop before activation"
out=$(cd "$repo" && bash scripts/setup --auto-merge no --one-way-doors "Database migrations; Emails sent to users" --yes 2>&1 </dev/null) \
  || fail "rerunning setup to configure one-way doors failed: $out"
echo "$out" | grep -q "Changed files" || fail "rerunning setup that changed files did not say to review them: $out"
grep -qx -- "- Database migrations" "$repo/docs/agents/one-way-doors.md" && grep -qx -- "- Emails sent to users" "$repo/docs/agents/one-way-doors.md" \
  || fail "one-way doors were not listed in docs/agents/one-way-doors.md"
[ "$(sed -n 1p "$repo/AGENTS.md")" = "# Demo" ] || fail "rerunning setup with --yes changed the project name"

doors="$repo/docs/agents/one-way-doors.md"
cp "$doors" "$work/generated" && chmod a-w "$doors" || exit 1
if [ ! -w "$doors" ]; then
  out=$(cd "$repo" && bash scripts/setup --one-way-doors "Change the list" --yes 2>&1 </dev/null) &&
    fail "setup replaced a read-only door document"
  [ ! -w "$doors" ] && cmp -s "$work/generated" "$doors" || fail "read-only doors lost their mode or contents"
fi
chmod u+w "$doors" || exit 1

# A failed rename must leave the original available for a retry.
# Setup puts Git Bash utilities first on PATH, so override mv for this rerun only.
out=$(
  cd "$repo" || exit 1
  mv() {
    if [ "${!#}" = docs/agents/one-way-doors.md ]; then
      echo 'Simulated door rename failure' >&2
      return 1
    fi
    command mv "$@"
  }
  export -f mv
  bash scripts/setup --one-way-doors "Change the list" --description Pending --yes 2>&1 </dev/null
) && fail "setup reported success after the door update failed"
grep -Fxq 'Simulated door rename failure' <<< "$out" || fail "setup did not reach the simulated door rename failure"
grep -Fq 'Cannot write docs/agents/one-way-doors.md' <<< "$out" && cmp -s "$work/generated" "$doors" ||
  fail "failed door update lost the original or omitted the reason: $out"
[ "$(sed -n 3p "$repo/AGENTS.md")" = "A demo app." ] || fail "failed door update changed the project description"

# A literal door called "none" can be updated and kept until explicit removal.
chmod 600 "$doors" || exit 1
permissions=$(LC_ALL=C ls -ld "$doors" | cut -c1-10)
out=$(cd "$repo" && umask 022 && bash scripts/setup --one-way-doors 'none;' --yes 2>&1 </dev/null) ||
  fail "setup could not save a door named none: $out"
[ "$(LC_ALL=C ls -ld "$doors" | cut -c1-10)" = "$permissions" ] || fail "updating doors changed permissions"
out=$(cd "$repo" && bash scripts/setup --yes 2>&1 </dev/null) || fail "accepting the literal door failed: $out"
grep -Fxq -- '- none' "$doors" || fail "accepting the saved door named none removed it"

(cd "$repo" && bash scripts/setup --auto-merge no --one-way-doors none --yes >/dev/null 2>&1) || fail "rerunning setup to turn auto-merge off failed"
[ -f "$repo/.github/optional/auto-merge.yml" ] && [ ! -f "$repo/.github/workflows/auto-merge.yml" ] \
  || fail "auto-merge off did not move the workflow back"
grep -q "two-way-door" "$repo/docs/agents/issue-tracker.md" && fail "auto-merge off left the door label line in issue-tracker.md"
[ -f "$repo/docs/agents/one-way-doors.md" ] && fail "one-way doors none left docs/agents/one-way-doors.md"
git -C "$repo" checkout -q -- . && git -C "$repo" clean -qfd

# Hand-written one-way doors
printf '%s\n' '# Release decisions' '' 'A rollback cannot recall a message.' '- Send mail' '  - Includes receipts' > "$work/notes" || exit 1
cp "$work/notes" "$doors" || exit 1
out=$(cd "$repo" && bash scripts/setup --yes 2>&1 </dev/null) || fail "accepting saved doors failed: $out"
cmp -s "$work/notes" "$doors" || fail "accepting saved doors changed the hand-written document"
out=$(cd "$repo" && bash scripts/setup --one-way-doors "Send mail; Publish packages" --yes 2>&1 </dev/null) &&
  fail "setup accepted a change that would replace hand-written notes"
cmp -s "$work/notes" "$doors" || fail "changing doors overwrote the hand-written document"
echo "$out" | grep -F 'docs/agents/one-way-doors.md' | grep -qi 'edit' || fail "missing manual door edit guidance: $out"
echo '- Publish packages' >> "$work/notes" || exit 1
cp "$work/notes" "$doors" || exit 1
out=$(cd "$repo" && bash scripts/setup --one-way-doors "Send mail;Publish packages" --yes 2>&1 </dev/null) ||
  fail "setup rejected the same doors without a space after the separator: $out"
cmp -s "$work/notes" "$doors" || fail "repeating the same list changed the hand-written document"
printf '%s\n' '# Delivery' '- Deploy; notify customers' > "$work/notes" || exit 1
cp "$work/notes" "$doors" || exit 1
out=$(cd "$repo" && bash scripts/setup --one-way-doors "Deploy;notify customers" --yes 2>&1 </dev/null) &&
  fail "setup treated one hand-written door as two selected doors"
cmp -s "$work/notes" "$doors" || fail "setup replaced the single door"
rm -f "$doors" || exit 1

mkdir "$doors" || exit 1
out=$(cd "$repo" && bash scripts/setup --one-way-doors "Send mail" --yes 2>&1 </dev/null) &&
  fail "setup reported success with a directory in place of the door document"
echo "$out" | grep -Fq 'docs/agents/one-way-doors.md' || fail "missing door file error: $out"
rmdir "$doors" || exit 1

# --- Verifying the harness ----------------------------------------------------------

(cd "$repo" && bash scripts/setup --verify >/dev/null 2>&1) || fail "setup --verify failed on a freshly set-up project"
grep -v "lychee --offline" "$repo/scripts/check" > "$work/check" && cp "$work/check" "$repo/scripts/check"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with a line removed from scripts/check"
echo "$out" | grep -q "scripts/check" || fail "setup --verify did not name scripts/check: $out"
git -C "$repo" checkout -q -- scripts/check

# An extra line can change behavior while retaining every original line.
echo 'echo changed' >> "$repo/scripts/bug-review"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) && fail "accepted content that differs from the tag"
grep -q 'scripts/bug-review' <<< "$out" || fail "did not identify the release mismatch"
git -C "$repo" checkout -- scripts/bug-review

# A CLAUDE.md hides AGENTS.md from Claude Code, so scripts/check and --verify fail on one, at the root or in a
# subfolder, and name the fix. A CLAUDE.md that only imports AGENTS.md passes.
says_fold_claude_md() { echo "$1" | grep "CLAUDE.md" | grep "Claude Code" | grep "AGENTS.md" | grep -q "delete"; }
printf '# Our notes\n\nUse tabs.\n' > "$repo/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) && fail "scripts/check passed with a CLAUDE.md beside AGENTS.md"
says_fold_claude_md "$out" || fail "scripts/check did not say to move CLAUDE.md's rules into AGENTS.md and delete it: $out"
out=$(cd "$repo" && bash scripts/setup --verify 2>&1) && fail "setup --verify passed with a CLAUDE.md beside AGENTS.md"
says_fold_claude_md "$out" || fail "setup --verify did not say to move CLAUDE.md's rules into AGENTS.md and delete it: $out"
printf '@AGENTS.md\n' > "$repo/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) || fail "scripts/check failed on a CLAUDE.md that only imports AGENTS.md: $out"
git -C "$repo" checkout -- CLAUDE.md
mkdir -p "$repo/packages/web"
printf '# Web notes\n' > "$repo/packages/web/CLAUDE.md"
out=$(cd "$repo" && bash scripts/check 2>&1) && fail "scripts/check passed with a CLAUDE.md in a subfolder"
echo "$out" | grep -q "packages/web/CLAUDE.md" || fail "scripts/check did not name packages/web/CLAUDE.md: $out"
rm -r "$repo/packages"

# --- Language tool sets ---------------------------------------------------------------

# has_tool_set REPO LANGUAGE "settings files" "line in scripts/check" "line in check.yml" "line in pre-commit" "line in .gitignore"
has_tool_set() {
  local repo=$1 language=$2 file
  local -a configs=()
  for file in $3; do
    [ -f "$repo/$file" ] || fail "$language: setup did not write $file"
  done
  for file in $3; do
    case "$file" in package.json | pyproject.toml) continue ;; esac
    grep -qxF "$file" "$repo/.github/harness-paths" || fail "$language: $file is not in .github/harness-paths"
    configs+=("$file")
  done
  check_edit_rules "$repo" "${configs[@]}"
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

out=$(legacy_project pyproj --language python) || fail "setup --language python exited non-zero: $out"
has_tool_set "$work/pyproj" python "pyproject.toml ruff.toml pyrightconfig.json" \
  "uv run --frozen ruff format --check ." "uv sync --locked" "ruff format" ".venv/"
(cd "$work/pyproj" && bash scripts/setup --yes >/dev/null 2>&1 </dev/null) || fail "python: rerunning setup failed"
[ "$(grep -c "^# setup: python" "$work/pyproj/scripts/check")" -eq 1 ] || fail "python: rerunning setup wired the tools a second time"
[ -z "$(git -C "$work/pyproj" status --porcelain)" ] || fail "python: rerunning setup with --yes changed files: $(git -C "$work/pyproj" status --porcelain)"

out=$(legacy_project tsproj --language typescript) || fail "setup --language typescript exited non-zero: $out"
(
  set -e
  # Stage the formatter example separately so the installation stays clean.
  git -C "$work/tsproj" worktree add -q --detach "$work/format-project" HEAD
  cd "$work/format-project"
  test -s .github/review-declaration && test -s .github/review-declaration.json || exit 1
  for file in .github/review-declaration*; do
    sed '1s/^/ /' "$file" > "$work/edit"
    mv "$work/edit" "$file"
  done
  echo 'export const count = 1;' > app.cjs
  echo 'export {};' > app.mts
  echo 'export {};' > app.cts
  git add .github/review-declaration* app.cjs app.mts app.cts
  mkdir "$work/formatter"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "$calls"' > "$work/formatter/npx"
  chmod +x "$work/formatter/npx"
  calls="$work/formatted" PATH="$work/formatter:$PATH" bash .githooks/pre-commit
  [ "$(cat "$work/formatted")" = '--no -- prettier --write --log-level warn -- app.cjs app.cts app.mts' ] || {
    cat "$work/formatted" >&2
    exit 1
  }
)
[ "$?" = 0 ] || fail "TypeScript formatting must leave the review helper alone"
has_tool_set "$work/tsproj" typescript "package.json eslint.config.js tsconfig.json .prettierrc.json" \
  "npx --no -- eslint ." "npm ci" "prettier --write" "node_modules/"
(
  set -e
  cd "$work/tsproj"
  # Record the actual client arguments, including globs after shell expansion.
  mkdir "$work/record"
  cat > "$work/record/npx" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG.npx"
STUB
  chmod +x "$work/record/npx"
  export PATH="$work/record:$PATH"
  bash scripts/check
  grep -Fxq -- '--no -- prettier --check **/*.{js,jsx,mjs,cjs,ts,tsx,mts,cts} !.github/*.cjs' "$GH_LOG.npx"
  grep -Fxq -- '--no -- eslint . --ignore-pattern .github/*.cjs' "$GH_LOG.npx"
  grep -Fxq -- '--no -- vitest run --passWithNoTests --exclude .github/*.cjs' "$GH_LOG.npx"
  if grep -Fxq -- '--no -- tsc' "$GH_LOG.npx"; then exit 1; fi
  for ext in mts cts ts tsx; do
    echo 'export {};' > "app.$ext"
    : > "$GH_LOG.npx"
    bash scripts/check
    grep -Fxq -- '--no -- tsc' "$GH_LOG.npx" || { echo "tsc skipped .$ext" >&2; exit 1; }
    rm "app.$ext"
  done
  echo '// staged' >> .github/door.cjs
  echo 'export {};' > app.cjs
  git add .github/door.cjs app.cjs
  bash .githooks/pre-commit
  grep -Fxq -- '--no -- prettier --write --log-level warn -- app.cjs' "$GH_LOG.npx"
)
[ "$?" = 0 ] || fail "typescript: project checks must skip harness CommonJS files and keep application files"

# A fresh clone has no local hook configuration. Check the hook directly and
# let CI see the committed file even after its deletion has been staged.
check_later_language() {
  local project=$1 file=$2 language=$3 output
  git clone -q "$GH_REMOTES/$project.git" "$work/later-$project" || return 1
  (
    set -e
    cd "$work/later-$project"
    mkdir vendor
    echo > "vendor/$file"
    git add "vendor/$file"
    bash .githooks/pre-commit
    echo > "$file"
    git add "$file"
    if output=$(bash .githooks/pre-commit 2>&1); then exit 1; fi
    [[ "$output" == *"Configure $language"* ]]
    git commit -qm "Add $language"
    git rm -q "$file"
    bash .githooks/pre-commit
    if output=$(CI=true bash scripts/check 2>&1); then exit 1; fi
    [[ "$output" == *"Configure $language"* ]]
  )
}
check_later_language pyproj added.ts typescript
[ "$?" = 0 ] || fail "Python preset misses later TypeScript in the hook or CI"
check_later_language tsproj added.py python
[ "$?" = 0 ] || fail "TypeScript preset misses later Python in the hook or CI"

# A fixed preset keeps its tools while exposing the saved project settings.
(
  set -e
  cd "$work/pyproj"
  printf 'yes\n' | bash scripts/setup >"$work/fixed-review" 2>&1
  grep -Fq 'Python (fixed preset)' "$work/fixed-review"
  grep -Fq 'Advanced' "$work/fixed-review"
  if grep -Eq 'download the selected tools|Merge two-way-door' "$work/fixed-review"; then exit 1; fi
  test -z "$(git status --porcelain)"
  printf 'A\nsample:high\nsession\nNotify users\nyes\n' | bash scripts/setup >"$work/fixed-review" 2>&1
  grep -Fxq 'claude=sample:high' .github/reviewer-settings
  grep -Fxq 'codex=session' .github/reviewer-settings
  grep -Fxq -- '- Notify users' docs/agents/one-way-doors.md
  test ! -e .github/tooling.json
  git diff --exit-code HEAD -- scripts/check .githooks .github/workflows pyproject.toml ruff.toml pyrightconfig.json
)
[ "$?" = 0 ] || fail "fixed preset rerun must retain its tools and offer reviewers and one-way doors in Advanced"

# --- Existing projects ------------------------------------------------------------------

# A project with its own README, .gitignore, Claude settings, npm scripts, Python tools and a CRLF file.
existing_project() {
  local repo="$work/$1"
  git init -q --bare "$work/remotes/$1.git"
  git init -q "$repo"
  printf '# %s\n' "$1" > "$repo/README.md"
  printf 'node_modules/\n.env*\n' > "$repo/.gitignore"
  mkdir -p "$repo/.claude"
  printf '{\n  "permissions": {\n    "allow": ["Bash(npm test)"], "ask": ["Edit(private/**)"], "deny": ["Edit(**/AGENTS.md)"]\n  }\n}\n' > "$repo/.claude/settings.json"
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

existing_project interactive
out=$(cd "$work/interactive" && printf '\n' | bash "$setup" 2>&1)
[[ "$out" == *"Start a new project, or add the harness to this one ("*"Choose [existing]:"*"Project name"* ]] ||
  fail "setup without flags did not offer adoption by default: $out"
out=$(cd "$work/interactive" && printf '\n' | bash "$setup" --push no 2>&1)
[[ "$out" == *"Choose [existing]:"*"Project name"* ]] ||
  fail "setup --push no did not offer adoption by default: $out"
out=$(cd "$work/interactive" && printf '\n' | bash "$setup" --name Demo 2>&1)
[[ "$out" == *"Choose [existing]:"*"One sentence:"* && "$out" != *"Project name"* ]] ||
  fail "setup --name did not offer adoption and keep the project name: $out"
out=$(cd "$work/interactive" && printf '\n' | bash "$setup" --description Demo 2>&1)
[[ "$out" == *"Choose [existing]:"*"Project name"* ]] ||
  fail "setup --description did not offer adoption: $out"
for flag in --new --release; do
  args=("$flag")
  [ "$flag" != --release ] || args+=(v9.8.7)
  out=$(cd "$work/interactive" && bash "$setup" "${args[@]}" --name Demo </dev/null 2>&1)
  [[ "$out" == *"empty clone"* && "$out" != *"Choose [existing]:"* ]] ||
    fail "$flag did not require an empty clone: $out"
done

adopt() { # name, then an optional replacement for the default choices
  local name=$1
  shift
  if [ "$#" -eq 0 ]; then set -- --auto-merge no --required-checks yes --push yes; fi
  (cd "$work/$name" && bash "$setup" --existing --name "Proj" --description "An existing project." \
    --one-way-doors none --yes "$@" 2>&1 </dev/null)
}

if ! command -v jq >/dev/null 2>&1; then
  echo "setup.test.sh: existing-project cases skipped; they need jq (CI has it)." >&2
else
  existing_project proj
  repo="$work/proj"
  : > "$GH_LOG"
  out=$(adopt proj) || fail "setup --existing exited non-zero: $out"
  grep -qx "api -X PUT repos/{owner}/{repo}/vulnerability-alerts" "$GH_LOG" &&
    grep -qx "api -X PUT repos/{owner}/{repo}/automated-security-fixes" "$GH_LOG" ||
    fail "first adoption did not enable Dependabot when both controls were off"
  [ "$(git -C "$repo" branch --show-current)" = adopt-harness ] || fail "setup --existing did not work on an adopt-harness branch"
  [ "$(sed -n 1p "$repo/AGENTS.md")" = "# Proj" ] || fail "existing: AGENTS.md title is not the project name"
  [ "$(cat "$repo/README.md")" = "# proj" ] || fail "existing: setup changed the project's README.md"
  check_edit_rules "$repo" --existing ruff.toml
  jq -e '.permissions | .allow == ["Bash(npm test)"] and .ask == ["Edit(private/**)"] and
    (.deny | index("Edit(**/AGENTS.md)"))' "$repo/.claude/settings.json" >/dev/null 2>&1 \
    || fail "existing: setup changed the project's permissions"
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

  # Adoption still supports its optional workflow. Release installations stay manual.
  (
    set -e
    existing_project legacy
    : > "$GH_LOG"
    adopt legacy --auto-merge yes --required-checks no --push no >"$work/legacy-log" || { cat "$work/legacy-log"; exit 1; }
    cd "$work/legacy"
    template_workflow="$template/.github/optional/auto-merge.yml"
    cmp "$template_workflow" .github/workflows/auto-merge.yml
    test ! -e .github/optional/auto-merge.yml
    grep -Fq 'two-way-door' docs/agents/issue-tracker.md
    for label in one-way-door two-way-door; do grep -Fxq "label create $label --force" "$GH_LOG"; done
    bash scripts/setup --yes --auto-merge no --required-checks no --dependabot no >"$work/legacy-log"
    cmp "$template_workflow" .github/optional/auto-merge.yml
    test ! -e .github/workflows/auto-merge.yml
    if grep -Fq 'two-way-door' docs/agents/issue-tracker.md; then exit 1; fi
  )
  [ "$?" = 0 ] || fail "adoption did not activate and restore the original optional workflow"

  existing_project unknown
  : > "$GH_LOG"
  out=$(GH_STUB_DEPENDABOT=unreadable adopt unknown) || fail "adoption with unreadable settings failed: $out"
  grep -Eq 'api -X (PUT|DELETE) .*/(vulnerability-alerts|automated-security-fixes)' "$GH_LOG" && fail "adoption changed unreadable settings"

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
