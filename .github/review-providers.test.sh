#!/usr/bin/env bash
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. "$here/offline.sh" "$work" || exit 1
cd "$work"
gate=$here/review-pass
script=$here/../scripts/bug-review

prepare() {
  git init -q -b main "$1"
  cd "$1"
  mkdir .github
  echo scope > REVIEW.md
  git add .
  git -c user.name=t -c user.email=t@example.com commit -qm base
  git remote add origin .
  git fetch -q origin main
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  base=$(git rev-parse HEAD)
  git switch -qc change
  if [ -n "$settings" ]; then echo "$settings" > .github/harness-config.json; fi
  if [[ -n ${legacy:-} ]]; then
    printf '%s\n' "$legacy" > .github/reviewer-settings
    printf 'agents=%s\nreviewers=1\nreviewer_hash=%s\n' "$agents" "$(git hash-object .github/reviewer-settings)" > .github/harness-choices
  fi
  echo change > app
  git add .
  git -c user.name=t -c user.email=t@example.com commit -qm change
  head=$(git rev-parse HEAD)
}

reserve() {
  prepare "$1"
  id=$(bash "$script" --begin-round "$head" "$base" origin/main 86 "$2" "$3" author)
}

settings=
for provider in claude codex; do
  reserve "$work/$provider" "$provider" Lightweight
  node "$gate" assignments "$id" | node -e '
    const assert = require("node:assert/strict")
    const {level, reviewers, range} = JSON.parse(require("fs").readFileSync(0))
    assert.equal(level, "Lightweight")
    assert.equal(range, process.argv[2])
    for (const role of ["standards", "issue", "bug", "security"]) {
      assert.deepEqual(reviewers[role], {provider:process.argv[1]})
    }
  ' "$provider" "$base..$head"
done

REVIEW_SESSION_MODEL=gpt-6.3-astra REVIEW_SESSION_EFFORT=medium reserve "$work/inherited" codex Comprehensive
node "$gate" assignments "$id" | grep -F '"bug":{"provider":"codex","model":"gpt-6.3-astra","effort":"medium"}'
agents=codex legacy='codex=session' reserve "$work/old-default" claude Lightweight
node "$gate" assignments "$id" | grep -F '"standards":{"provider":"claude"}'
for agents in codex both; do
  legacy=codex=gpt-6.3-astra:medium
  if [[ $agents == both ]]; then legacy+=$'\nclaude=claude-opus-4-7:high'; fi
  reserve "$work/old-$agents" claude Lightweight
  if [[ $agents == both ]]; then expected=claude-opus-4-7; else expected=gpt-6.3-astra; fi
  node "$gate" assignments "$id" | node -e '
    const assert = require("node:assert/strict")
    const {reviewers} = JSON.parse(require("fs").readFileSync(0))
    assert.equal(reviewers.standards.model, process.argv[1])
    assert.deepEqual(reviewers.issue, reviewers.standards)
    assert.deepEqual(reviewers.bug, {provider:"claude"})
  ' "$expected"
done
if legacy='codex=other:bad' agents=codex reserve "$work/broken" codex Lightweight 2>"$work/problem"; then exit 1; fi
grep -F 'reviewer settings' "$work/problem"
unset legacy
settings='{"reviewers":{"issue":null,"standards":null,"security":null,"bug":{"provider":["codex"],"model":"other","effort":"high"}}}'
if reserve "$work/bad-provider" claude Lightweight 2>"$work/problem"; then echo "accepted non-string provider"; exit 1; fi
grep -F 'reviewer settings' "$work/problem"
codex='{"provider":"codex","model":"gpt-6.3-astra","effort":"medium"}'
claude='{"provider":"claude","model":"claude-opus-4-7","effort":"high"}'
settings='{"reviewers":{"issue":null,"standards":'$codex',"security":'$claude',"bug":'$claude'}}'
reserve "$work/mixed" codex Lightweight
echo '{}' > .github/harness-config.json
node "$gate" assignments "$id" | node -e '
  const assert = require("node:assert/strict")
  const {level, reviewers} = JSON.parse(require("fs").readFileSync(0))
  assert.equal(level, "Comprehensive")
  assert.deepEqual(reviewers.issue, {provider:"codex"})
  assert.deepEqual(reviewers.standards, JSON.parse(process.argv[1]))
  assert.deepEqual(reviewers.security, JSON.parse(process.argv[2]))
  assert.deepEqual(reviewers.bug, reviewers.security)
' "$codex" "$claude"

mkdir "$work/bin"
cat > "$work/bin/codex" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $1 == --version ]]; then echo 'codex-cli 1.0'; exit; fi
printf '%s\n' "$@" >> "$LOG"
cat > "$LOG.stdin"
if [[ -n ${BLOCK:-} ]]; then echo "secret-value $BLOCK" >&2; exit 1; fi
while [[ $1 != -o ]]; do shift; done
printf 'OpenAI Codex v1.0\n--------\nmodel: %s\nreasoning effort: medium\n--------\nuser\n' "${MODEL:-gpt-6.3-astra}" >&2
echo "No findings." > "$2"
STUB
printf '#!/usr/bin/env bash\nexit 1\n' > "$work/bin/claude"
chmod +x "$work/bin/codex" "$work/bin/claude"
export PATH="$work/bin:$PATH" LOG="$work/log"
offline_tools "$work/bin" codex claude
git restore .github/harness-config.json
launch() { echo 'Read the rules.' | bash "$script" --assignment "$id" "$1"; }
reject() {
  if "$@" >"$work/error" 2>&1; then echo "Unexpected success: $*"; exit 1; fi
}
launch Standards > "$work/out"
grep -Fx 'No findings.' "$work/out"
grep -Fx 'Read the rules.' "$LOG.stdin"
grep -Fx '+change' "$LOG.stdin"
for flag in --ephemeral read-only --model gpt-6.3-astra model_reasoning_effort=medium; do grep -Fx -- "$flag" "$LOG"; done
reject launch Standards
test "$(grep -c '^exec$' "$LOG")" = 1
node "$gate" reply "$id" Standards | cmp - "$work/out"

cat > "$work/bin/claude" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $1 == --version ]]; then echo '2.1.345'; exit; fi
printf '%s\n' "$@" > "$LOG.claude"
cat > "$LOG.claude-stdin"
text='No findings.'
if [[ -n ${MIXED:-} ]]; then
  printf '[{"type":"assistant","parent_tool_use_id":null,"message":{"model":"%s","content":[{"type":"text","text":"No findings."}]}},{"type":"result","subtype":"success","is_error":false,"modelUsage":{"claude-opus-4-7":{},"secret-value":{}},"effort":"high","result":"No findings."}]\n' "$MIXED"
  exit
fi
effort=$(printf '"effort":"%s",' "${EFFORT-high}")
if [[ -n ${BAD_RESULT:-} ]]; then text=secret-value; effort=; fi
printf '{"type":"result","subtype":"success","is_error":false,"modelUsage":{"%s":{}},%s"stop_reason":"%s","result":"%s","structured_output":{"status":"complete","reason":"%s","reviewed_files":["app",".github/harness-config.json"],"findings":[]}}\n' \
  "${MODEL:-claude-opus-4-7}" "$effort" "${BAD_RESULT:-end_turn}" "$text" "$text"
STUB
chmod +x "$work/bin/claude"
offline_tools "$work/bin" claude
launch Security > "$work/security"
grep -Fx 'No findings.' "$work/security"
for flag in --tools --strict-mcp-config --model claude-opus-4-7 --effort high; do grep -Fx -- "$flag" "$LOG.claude"; done
EFFORT=low reject launch Refute.1
grep -F 'effort mismatch' "$work/error"
bug() { BUG_REVIEW_PASS="$id" bash "$script" --agent "$1" "$base"; }
reject bug codex
grep -F 'wrong Bug assignment' "$work/error"
bug claude | grep -F 'Claude Code 2.1.345 (claude-opus-4-7, high), no findings.'

reserve "$work/plain" codex Comprehensive
MIXED=claude-opus-4-7 launch Security > "$work/plain-answer" 2>"$work/plain-note"
grep -Fx 'No findings.' "$work/plain-answer"
grep -F 'source=text attribution=match' "$work/plain-note"
MIXED=secret-value reject launch Refute.1
grep -F 'attribution=conflict' "$work/error"
if grep -q secret-value "$work/error"; then echo "leaked Claude model"; exit 1; fi

for reason in max_tokens end_turn; do
  reserve "$work/$reason" codex Comprehensive
  if [[ $reason == max_tokens ]]; then
    BAD_RESULT=$reason reject bug claude
    grep -F 'stop_reason=max_tokens' "$work/error"
  else
    MODEL=secret-value BAD_RESULT=$reason reject bug claude
    grep -F 'model mismatch' "$work/error"
  fi
  if grep -q secret-value "$work/error"; then echo "leaked Claude result"; exit 1; fi
done

settings='{"reviewers":{"issue":'$codex',"standards":'$codex',"security":null,"bug":'$codex'}}'
reserve "$work/combined" claude Lightweight
launch Combined > "$work/combined-report"
reviewer=$(sed -n 's/^Reviewer: //p' "$work/combined-report")
combined() {
  node -e '
    const [id,range,reviewer] = process.argv.slice(1)
    const section = {status:"complete",summary:"No findings.",findings:[]}
    console.log(JSON.stringify({id,range,axis:"Combined",reviewer,level:"Lightweight",reason:"Local only.",
      sections:{Issue:section,Standards:section,Bug:section}}))
  ' "$id" "$base..$head" "$1" | node "$gate" combined "$id"
}
reject combined unrelated
combined "$reviewer"

for blocked in quota 'not logged in' cancelled; do
  reserve "$work/$blocked" claude Lightweight
  BLOCK=$blocked reject launch Combined
  if grep -q secret-value "$work/error"; then echo "leaked provider error"; exit 1; fi
  case $blocked in
    quota) grep -F quota "$work/error" ;;
    cancelled) grep -F cancelled "$work/error" ;;
    *) grep -F 'sign in' "$work/error" ;;
  esac
  reject launch Combined
  reject combined unrelated
done

standalone() {
  bash "$script" --begin-round "$head" "$base" origin/main "$1" codex Comprehensive author standalone
}

settings='{"reviewers":{"issue":null,"standards":'$codex',"security":null,"bug":null}}'
prepare "$work/standalone"
echo unrelated > notes
reject standalone -
grep -F 'clean working tree' "$work/error"
rm notes
id=$(standalone -)
launch Standards | grep -Fx 'No findings.'
reject standalone -
grep -F 'already reserved' "$work/error"

settings='{"reviewers":{"issue":null,"standards":null,"security":'$claude',"bug":null}}'
prepare "$work/saved-security"
echo unrelated >> app
reject standalone -
grep -F 'clean working tree' "$work/error"

settings='{"reviewers":{"issue":'$codex',"standards":null,"security":null,"bug":'$claude'}}'
prepare "$work/optional-roles"
echo unrelated >> app
reject standalone 86
grep -F 'clean working tree' "$work/error"
id=$(standalone -)
node "$gate" native "$id" Standards
grep -Fx unrelated app
