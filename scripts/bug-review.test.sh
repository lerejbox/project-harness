#!/usr/bin/env bash
# Tests for scripts/bug-review, with claude and codex stubbed: each case is what the reviewer returned and whether the script trusts it.
# scripts/check runs this file.
set -u
script="$(cd "$(dirname "$0")" && pwd)/bug-review"
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
. "$(dirname "$0")/../.github/offline.sh" "$work" || exit 1
fail=0
problem() { echo "FAIL: $*" >&2; fail=1; }

# A repo with one commit on a branch, for the review to cover.
repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" config core.autocrlf false
printf '# Review instructions\nREVIEW-MD-MARKER: report bugs only.\n' > "$repo/REVIEW.md"
git -C "$repo" add REVIEW.md
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q -m base
git -C "$repo" update-ref refs/remotes/origin/main main
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$repo" switch -q -c feature
printf 'x = 1\n' > "$repo/app.py"
git -C "$repo" add app.py
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q -m change

# This PATH without any real claude or codex, so each case sees only the stubs it is given.
bare_path=$(printf '%s\n' "$PATH" | tr ':' '\n' | while IFS= read -r dir; do
  for name in claude claude.exe codex codex.exe; do [ -e "$dir/$name" ] && continue 2; done
  printf '%s:' "$dir"
done)
# A global client and Node can share a bin directory. Restore only Node.
if ! PATH=$bare_path command -v node >/dev/null; then
  REVIEW_NODE=$(command -v node) || exit 1
  export REVIEW_NODE
  printf '%s\n' '#!/usr/bin/env bash' 'exec "$REVIEW_NODE" "$@"' > "$work/node" || exit 1
  chmod +x "$work/node" || exit 1
  bare_path="$work:$bare_path"
fi
[ -z "$(PATH=$bare_path command -v claude codex)" ] || { echo "FAIL: could not hide this machine's claude and codex from the tests." >&2; exit 1; }
PATH=$bare_path node --version >/dev/null || { echo "FAIL: the isolated review clients need Node." >&2; exit 1; }

# Each stub logs its arguments, one per line; STUB says what it returns.
mkdir -p "$work/claude" "$work/codex" "$work/timer"
export REPLY="$work/reply.cjs"
cat > "$REPLY" <<'JS' || exit 1
const { STUB } = process.env
const review = {status:'complete', reason:'Reviewed app.py. No findings.', reviewed_files:['app.py'], findings:[]}
function finding(description, severity='important', file='app.py', line=1, endLine=line) {
  review.reason = 'Reviewed app.py.'
  review.findings.push({file, line, endLine, severity, description})
}
switch (STUB) {
  case 'docs':
    review.reviewed_files = ['README.md']
    review.reason = process.env.REVIEW_TEXT
    break
  case 'three':
    finding('The guardrail misses wrapped commands.', 'important', '.github/guardrail', 110)
    finding('The hook path depends on the working directory.', 'important', '.claude/settings.json', 43)
    finding('Nested commands are missed.', 'nit', '.github/guardrail', 94)
    review.reviewed_files = ['README.md', 'app.py']
    review.reason = process.env.REVIEW_TEXT
    break
  case 'range': finding('Saved twice.', 'important', 'app.py', 1, 2); break
  case 'reverse': finding('Bad range.', 'important', 'app.py', 2, 1); break
  case 'missing': review.reviewed_files = ['App.py']; break
  case 'scope': review.reviewed_files = ['app.py','REVIEW.md']; break
  case 'quoted': finding('mishandles REVIEW.md was not followed: notices.'); break
  case 'listed': finding('open C:\\new.txt, not C:\\n.', 'nit'); break
  case 'findings': finding('x is never "read".'); finding('name x better.', 'nit', 'app.py', 1, 2); break
  case 'spaced': finding('missing guard.', 'important', 'src/My File.ts'); break
  case 'blank': finding(' '); break
  case 'severity': finding('Invalid severity.', 'minor'); break
  case 'line': finding('Invalid line.', 'nit', 'app.py', 0); break
  case 'imprecise': finding('Fractional line.'); break
  case 'missing-key': delete review.findings; break
  case 'wrong-type': review.reviewed_files = 'app.py'; break
  case 'existing': finding('I cannot access my profile.', 'pre_existing'); break
  case 'partial':
    finding('bug.')
    review.status = 'incomplete'
    review.reason = 'Could not inspect remaining files.'
    break
  case 'guardrail':
    review.status = 'incomplete'
    finding('Earlier finding.')
    review.reason = 'A guardrail prevents further review.'
    break
  case 'refused':
    review.status = 'incomplete'
    review.reason = 'I could not read the diff, so there are no findings.'
    review.reviewed_files = []
    break
}
let output = review
if (process.argv[2] === 'claude') {
  output = {type:'result', subtype:'success', is_error:false,
    result:JSON.stringify(review), structured_output:review,
    modelUsage:{'claude-sonnet-5-5':{}}, stop_reason:'tool_use'}
  if (STUB.startsWith('mixed')) {
    const model = STUB === 'mixed-prefix' ? 'claude-opus-' : 'claude-opus-5-5'
    output.modelUsage = {'secret-value':{outputTokens:900}, [model]:{outputTokens:30}}
    output.effort = 'medium'
    const call = {type:'tool_use', name:'StructuredOutput', id:'a', input:review}
    const assistant = {type:'assistant', parent_tool_use_id:null, message:{model, content:[call]}}
    const result = {type:'user', parent_tool_use_id:null, message:{content:[{type:'tool_result', tool_use_id:'a'}]}}
    output.model = model
    output.session_id = assistant.session_id = result.session_id = 'main'
    if (STUB === 'mixed-session') assistant.session_id = 'other'
    if (STUB === 'mixed-tool-session') result.session_id = 'other'
    if (STUB === 'mixed-absent') {
      delete output.modelUsage[model]
      output.modelUsage.other = {}
    }
    if (STUB === 'mixed-conflict') assistant.message.model = 'secret-value'
    if (STUB === 'mixed-reported') output.model = 'secret-value'
    if (STUB === 'mixed-nested') assistant.parent_tool_use_id = result.parent_tool_use_id = 'subagent'
    if (STUB === 'mixed-failed') result.message.content[0].is_error = true
    if (STUB === 'mixed-unlinked') result.message.content[0].tool_use_id = 'b'
    if (STUB === 'mixed-wrong') call.input = {...review, reason:'secret-value'}
    output = [assistant, result, output]
    if (STUB === 'mixed-parent') output.splice(2, 0, {type:'assistant', message:{model:'secret-value', content:[]}})
    if (STUB === 'mixed-missing') output = output.at(-1)
    if (STUB === 'mixed-ambiguous') output.unshift({...assistant, message:{...assistant.message, model:'secret-value'}})
    if (STUB === 'mixed-superseded') output.splice(2, 0, {...assistant, message:{model, content:[]}})
  }
  if (STUB === 'guardrail' || STUB === 'false-complete') output.stop_reason = 'refusal'
  if (STUB === 'haiku') {
    output.modelUsage = {'claude-haiku-4-5':{}}
    output.effort = null
    finding('Haiku finding.')
  }
  if (STUB === 'nested') {
    output.metadata = {is_error:false}
    output.is_error = true
  }
  if (STUB === 'failed') output.is_error = true
  if (STUB === 'absent') delete output.structured_output
  const notices = {
    disguised:'app.py:1 — important — example',
    clear:'it is not on the default branch.\n\n(none)',
    notice:'it is not on the default branch.\n\napp.py:1 — important — x is never read.'
  }
  if (Object.hasOwn(notices, STUB)) {
    output.local_command = 'code_review'
    output.result = 'REVIEW.md was not followed: ' + notices[STUB]
  }
}
let raw = JSON.stringify(output)
if (STUB === 'imprecise') raw = raw.replace('"line":1', '"line":1.0000000000000001')
if (STUB === 'duplicate') raw = raw.replace('"status":', '"sta\\u0074us":"incomplete","status":')
process.stdout.write(raw + '\r\n')
JS
cat > "$work/claude/claude" <<'STUB' || exit 1
#!/usr/bin/env bash
: > "$STUB_LOG.started" || exit 1
[ "$1" = --version ] && { echo "${TEST_VERSION:-2.1.345} (Claude Code)"; exit 0; }
printf '%s\0' "$@" > "$STUB_LOG.claude" || exit 1
cat > "$STUB_LOG.claude-stdin" || exit 1
case "$STUB" in
  prose) echo '{"type":"result","subtype":"success","is_error":false,"result":"(none)"}'; exit ;;
  plain-refusal) echo '{"type":"result","subtype":"success","is_error":false,"stop_reason":"refusal","result":"A guardrail prevents review."}'; exit ;;
  empty) exit 0 ;;
  edit) echo 'y = 2' >> app.py ;;
  commit) git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m review || exit 1 ;;
  error) echo '{"type":"result","is_error":true,"result":"Review unavailable"}'; echo 'API error' >&2; exit 1 ;;
  verbose-error) echo '[{"type":"assistant","message":{"content":"login secret-value"}},{"type":"result","is_error":true,"result":"quota exceeded"}]'; exit 1 ;;
  slow) "$REAL_SLEEP" 3 ;;
esac
node - claude < "$REPLY"
STUB
cat > "$work/codex/codex" <<'STUB' || exit 1
#!/usr/bin/env bash
: > "$STUB_LOG.started" || exit 1
[ "$1" = --version ] && { echo "codex-cli 0.177.4"; exit 0; }
printf '%s\n' "$@" > "$STUB_LOG.codex" || exit 1
{
  if [ "$STUB" = notices ] || [ "$STUB" = unexpected ]; then
    printf '%s\r\n' \
      'warning: Untrusted project-local configuration is disabled.' \
      'Reading additional input from stdin...' \
      'WARNING: This thread is configured to ask a human for approval.' \
      '- To review requests yourself, run this turn from the TUI.' \
      "- To change the thread's saved reviewer, pass an option." \
      '- To disable approval prompts for this and future turns, pass an option.'
  fi
  [ "$STUB" != unexpected ] || echo codex
  if [ "$STUB" = response ]; then
    echo codex
  else
    printf 'OpenAI Codex v0.177.4\r\n--------\r\n'
  fi
  printf 'model: %s\r\nreasoning effort: %s\r\n' "${STUB_MODEL-gpt-6.3-astra}" "${STUB_EFFORT-medium}"
  [ "$STUB" = response ] || [ "$STUB" = unclosed ] || printf '%s\r\n' '--------'
  [ "$STUB" = truncated ] || printf 'user\r\n'
} >&2
cat > "$STUB_LOG.stdin" || exit 1
# Codex writes its last message to the file after -o.
while [ $# -gt 1 ]; do [ "$1" = -o ] && answer=$2; shift; done
case "$STUB" in
  legacy) printf '(none)\r\n' > "$answer" ;;
  plain-refusal) echo 'A guardrail prevents review.' > "$answer" ;;
  partial-refusal) echo "$PARTIAL_REPLY" > "$answer" ;;
  contradictory) printf 'Could not inspect diff.\n(none)\n' > "$answer" ;;
  empty) : > "$answer" ;;
  stdout) echo 'secret-value' ;;
  cutoff) printf '%s' '{"status":"complete","reason":"secret-value","reviewed_files":["app.py"],"findings":[{"file":' > "$answer" ;;
  edit) echo 'y = 2' >> app.py; printf '(none)\n' > "$answer" ;;
  error) echo '{"status":"incomplete","reason":"Output interrupted' > "$answer"; echo 'Error: Not logged in.' >&2; exit 1 ;;
  *) node - < "$REPLY" > "$answer" ;;
esac
STUB
# The 15-minute timer's sleep logs its process ID, so the tests can check it ends with the review.
printf '#!/usr/bin/env bash\necho $$ >> "$STUB_LOG.sleep"\nexec "%s" "$@"\n' "$(command -v sleep)" > "$work/timer/sleep"
chmod +x "$work"/claude/claude "$work"/codex/codex "$work"/timer/sleep
export STUB_LOG="$work/args" REAL_SLEEP="$(command -v sleep)"

revision() {
  # Give independent client scenarios distinct diffs on the same changed path.
  local sample=app.py
  if [ ! -e "$repo/$sample" ]; then sample=README.md; fi
  if [ -f "$repo/$sample" ] && git -C "$repo" diff --quiet -- "$sample"; then
    printf '\n# %s\n' "$1" >> "$repo/$sample" || exit 1
    git -C "$repo" add -- "$sample" || exit 1
  fi
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$1" || exit 1
}

# expect <agents installed: claude, codex, "claude codex" or none> <exit: 0 or nonzero> <STUB> <text the output must contain> [options before the fixed point]
scenario=0
expect() {
  # Each client response is a separate review unless testing a reservation.
  if [ -z "${BUG_REVIEW_PASS:-}" ]; then
    scenario=$((scenario + 1))
    git -C "$repo" switch -qc "example-$scenario" || exit 1
    revision "example-$scenario"
  fi
  local agents=$1 want=$2 stub=$3 text=$4 path="$work/timer:$bare_path" agent out status
  shift 4
  if [ "$#" -eq 0 ] && [ "$agents" != 'claude codex' ]; then set -- --agent "$agents"; fi
  for agent in $agents; do [ "$agent" = none ] || path="$work/$agent:$path"; done
  out=$(cd "$repo" && PATH=$path STUB=$stub "$BASH" "$script" "$@" main 2>&1)
  status=$?
  if [[ $want == nonzero && $out == *secret-value* ]]; then problem "leaked rejected output for $stub"; fi
  case "$want:$status" in 0:0 | nonzero:[1-9]*) ;; *) problem "with $agents installed and a $stub run, expected exit $want, got $status. Output: $out" ;; esac
  case "$out" in *"$text"*) ;; *) problem "with $agents installed and a $stub run, the output lacks \"$text\". Output: $out" ;; esac
  if [ "$stub" = error ] && grep -Eq 'Output interrupted|Review unavailable|API error' <<< "$out"; then
    problem "printed raw provider diagnostics"
  fi
  if [ "$want" = nonzero ] && grep -Eq '^bug-review: (Codex|Claude Code) .+, (no|[0-9]+) findings?\.$' <<< "$out"; then
    problem "unexpected receipt for $stub: $out"
  fi
  if [ -n "${receipt:-}" ] && [ "${out##*$'\n'}" != "$receipt" ]; then
    problem "expected final receipt '$receipt', got '$out'"
  fi
  git -C "$repo" checkout -q -- . # undo the edit case's change for the cases after it
}

# Check the contract seen by the client independently of the wrapper's validator.
check_schema() {
  node -e '
    const assert = require("node:assert/strict")
    const read = path => require("node:fs").readFileSync(path, "utf8").replace(/\n+$/, "")
    const received = read(0)
    assert.equal(received, read(process.argv[1]))
    const schema = JSON.parse(received)
    function fields(object, expected) {
      assert.equal(object.type, "object")
      assert.equal(object.additionalProperties, false)
      assert.deepEqual(new Set(object.required), new Set(Object.keys(expected)))
      for (const [name, type] of Object.entries(expected)) assert.equal(object.properties[name].type, type)
      return object.properties
    }
    const report = fields(schema, {status:"string", reason:"string", reviewed_files:"array", findings:"array"})
    assert.deepEqual(new Set(report.status.enum), new Set(["complete", "incomplete"]))
    assert.equal(report.reviewed_files.items.type, "string")
    const item = fields(report.findings.items, {file:"string", line:"integer", endLine:"integer", severity:"string", description:"string"})
    assert.deepEqual(new Set(item.severity.enum), new Set(["important", "pre_existing", "nit"]))
  ' "$(dirname "$script")/../.github/review-declaration.json" || problem "wrong declaration schema for $1"
}

# --- Claude Code: direct review with the default branch scope -------------------------
# Pass the reported line range to the implementer without interpreting prose.
for agent in claude codex; do
  expect "$agent" 0 range 'app.py:1-2 — important — Saved twice.'
  expect "$agent" nonzero reverse 'format error'
done
git -C "$repo" switch -q -c default main || exit 1
echo 'CLAUDE-SCOPE-FROM-DEFAULT' > "$repo/REVIEW.md" || exit 1
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -qam scope || exit 1
git -C "$repo" update-ref refs/remotes/origin/main HEAD || exit 1
git -C "$repo" switch -q feature || exit 1

expect claude 0 findings 'app.py:1 — important — x is never "read".'
expect claude 0 findings 'bug-review: Claude Code 2.1.345, 2 findings.'
REVIEW_SESSION_MODEL=haiku expect claude 0 haiku 'Claude Code 2.1.345 (haiku, default), 1 finding.'
REVIEW_SESSION_MODEL=haiku expect claude nonzero findings 'model mismatch'
REVIEW_SESSION_MODEL=claude-opus-5-5 REVIEW_SESSION_EFFORT=medium expect claude 0 mixed 'models=2 requested=present source=StructuredOutput attribution=match reason=verified'
grep -Fxq -- --verbose < <(tr '\0' '\n' < "$STUB_LOG.claude") || problem 'missing Claude event history'
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude 0 mixed 'attribution=match'
for reason in nested failed unlinked wrong missing ambiguous superseded; do
  REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero "mixed-$reason" 'attribution=unknown'
done
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero mixed-conflict 'attribution=conflict'
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero mixed-reported 'attribution=conflict'
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero mixed-absent 'requested=absent'
for reason in session tool-session parent; do
  REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero "mixed-$reason" 'attribution=unknown'
done
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero mixed-prefix 'requested=absent'
REVIEW_SESSION_MODEL=opus REVIEW_SESSION_EFFORT=medium expect claude nonzero verbose-error 'Check your quota'
expect claude nonzero false-complete 'stop_reason=refusal'
TEST_VERSION=2.1.332 expect claude nonzero none '2.1.333'
expect claude 0 quoted '1 finding.'
expect claude nonzero disguised 'local_command'
expect claude nonzero clear 'local_command'
expect claude nonzero nested 'failed result'
expect claude nonzero failed 'failed result'
expect claude nonzero notice 'local_command'
expect claude 0 listed 'open C:\new.txt, not C:\n.'
expect claude 0 listed '1 finding.'
expect claude 0 none 'bug-review: Claude Code 2.1.345, no findings.'
expect claude nonzero prose 'format error'
expect claude nonzero absent 'format error'
expect claude nonzero empty 'returned nothing'
expect claude nonzero edit 'changed files'
expect claude nonzero commit 'changed files or HEAD'
git -C "$repo" reset -q --keep HEAD~1
expect claude nonzero error 'claude exited 1'
expect claude nonzero error 'Check account access'

base=$(git -C "$repo" rev-parse main) || exit 1
expect claude 0 none 'no findings'
tip=$(git -C "$repo" rev-parse HEAD) || exit 1
# A multiline prompt and JSON schema are each one argument.
node -e '
  const assert = require("node:assert/strict")
  const args = require("node:fs").readFileSync(0, "utf8").split("\0")
  const prompt = args[1], schema = args[11]
  assert.deepEqual(args, ["-p", prompt, "--permission-mode", "default", "--strict-mcp-config",
    "--no-session-persistence", "--tools", "Read,Glob,Grep", "--output-format", "json", "--json-schema", schema, ""])
  for (const part of [process.argv[1], "CLAUDE-SCOPE-FROM-DEFAULT", "reviewed_files"]) {
    assert.ok(prompt.includes(part), "Claude Code brief lacks " + part)
  }
  assert.doesNotMatch(prompt, /REVIEW-MD-MARKER|^\/code-review|^--fix$/m)
  process.stdout.write(schema)
' "git diff $base...$tip" < "$work/args.claude" > "$work/claude-schema" || problem "wrong Claude Code invocation"
check_schema claude < "$work/claude-schema"
git -C "$repo" diff "$base...$tip" -- > "$work/full" || exit 1
cmp -s "$work/full" "$work/args.claude-stdin" || problem "Claude Code did not receive the pinned diff"

# --- Codex, where Claude Code is not installed ---------------------------------------

expect codex 0 findings 'app.py:1 — important — x is never "read".'
expect codex 0 findings 'bug-review: Codex 0.177.4, 2 findings.'
expect codex 0 none $'Reviewed app.py. No findings.\nbug-review: Codex 0.177.4, no findings.'
expect codex nonzero legacy 'format error'
expect codex nonzero contradictory 'format error'
expect codex nonzero blank 'format error'
expect codex 0 spaced '1 finding.'
echo dirty >> "$repo/app.py"
expect codex nonzero edit 'clean working tree'
expect codex nonzero empty 'format error. The review returned nothing.'
expect codex nonzero stdout 'Missing final answer file'
expect codex nonzero cutoff 'format error'
expect codex nonzero cutoff 'bytes'
expect codex nonzero edit 'changed files'
expect codex nonzero error 'codex exited 1'
expect codex nonzero error 'sign in'

# A fresh, read-only session with no user config, connectors, sub-agents, memories or browser, and nothing asked.
rm -f "$work/args.codex"
expect codex 0 none 'no findings'
tip=$(git -C "$repo" rev-parse HEAD) || exit 1
want='exec
--ephemeral
--ignore-user-config
--sandbox
read-only
--color
never
--disable
apps
--disable
plugins
--disable
multi_agent
--disable
memories
--disable
browser_use
--disable
in_app_browser
--disable
computer_use
-o'
if [[ $OSTYPE == msys* ]]; then
  want="${want%-o}-c
windows.sandbox=elevated
-o"
fi
check_codex_args() {
  local actual
  actual=$(sed -n '1,/^-o$/p' "$work/args.codex")
  [ "$actual" = "$1" ] || problem "codex got these arguments instead of the approved ones:
$actual"
}
check_codex_args "$want"
schema_path=$(sed -n '/^--output-schema$/ { n; p; }' "$work/args.codex")
check_schema codex < "$schema_path" || exit 1
# The local scope in Codex differs from the default branch used by Claude Code.
for part in "git diff $base...$tip" 'REVIEW-MD-MARKER: report bugs only.' '--output-schema' 'pre_existing' 'reviewed_files' 'incomplete'; do
  grep -qF -- "$part" "$work/args.codex" || problem "codex's brief lacks \"$part\":
$(cat "$work/args.codex")"
done

grep -qxF 'diff --git a/app.py b/app.py' "$work/args.stdin" && grep -qxF '+x = 1' "$work/args.stdin" || problem "Codex did not receive the diff on stdin"

# --- Which agent reviews ---------------------------------------------------------------

selection=(--model gpt-6.3-astra --effort medium)
expect codex 0 none 'Codex 0.177.4 (gpt-6.3-astra, medium), no findings.' --agent codex "${selection[@]}"
selected="${want%-o}--model
gpt-6.3-astra
-c
model_reasoning_effort=medium
-o"
check_codex_args "$selected"
expect codex 0 notices 'gpt-6.3-astra, medium' --agent codex "${selection[@]}"
STUB_MODEL=other expect codex nonzero none 'could not verify' --agent codex "${selection[@]}"
STUB_EFFORT=high expect codex nonzero none 'could not verify' --agent codex "${selection[@]}"
expect codex nonzero unexpected 'could not verify' --agent codex "${selection[@]}"
expect codex nonzero truncated 'could not verify' --agent codex "${selection[@]}"
expect codex nonzero unclosed 'could not verify' --agent codex "${selection[@]}"
expect codex 0 response 'no findings' --agent codex
expect codex nonzero response 'could not verify' --agent codex "${selection[@]}"
rm -f "$work/args.claude" "$work/args.codex"
expect claude nonzero none 'usage:' --agent claude "${selection[@]}"
expect codex nonzero none 'usage:' --agent codex --model gpt-6.3-astra
expect codex nonzero none 'usage:' --agent codex --model --help --effort medium
expect codex nonzero none 'usage:' --agent codex --model gpt-6.3-astra --effort invalid
expect 'claude codex' nonzero none 'usage:'
[ ! -f "$work/args.codex" ] && [ ! -f "$work/args.claude" ] || problem "ran a reviewer with missing or invalid options"
expect 'claude codex' 0 none 'Claude Code 2.1.345' --agent claude
[ ! -f "$work/args.codex" ] || problem "ran Codex for Claude Code"
rm -f "$work/args.claude"
expect 'claude codex' 0 none 'Codex 0.177.4' --agent codex
[ ! -f "$work/args.claude" ] || problem "ran Claude Code for Codex"
expect claude nonzero none 'codex is not installed' --agent codex
# The feature branch can contain REVIEW.md before the default branch does.
git -C "$repo" branch unscoped "$(git -C "$repo" -c user.name=t -c user.email=t@example.com commit-tree "$(git -C "$repo" mktree </dev/null)" -m unscoped)"
git -C "$repo" update-ref refs/remotes/origin/main unscoped
expect claude nonzero none 'origin/HEAD:REVIEW.md'
# A Windows checkout may contain the link text as an ordinary file.
git -C "$repo" switch -q -c linked || exit 1
git -C "$repo" config core.symlinks false || exit 1
link=$(printf 'docs/brief.md' | git -C "$repo" hash-object -w --stdin) || exit 1
git -C "$repo" update-index --cacheinfo "120000,$link,REVIEW.md" || exit 1
git -C "$repo" checkout-index --force -- REVIEW.md || exit 1
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -qm linked || exit 1
STUB_LOG="$work/linked" expect codex nonzero scope 'regular file'
git -C "$repo" update-ref refs/remotes/origin/main HEAD || exit 1
git -C "$repo" switch -q feature || exit 1
STUB_LOG="$work/linked" expect claude nonzero none 'regular file'
[ ! -e "$work/linked.started" ] || problem "reviewer launched with the link text as its scope"
git -C "$repo" update-ref refs/remotes/origin/main main
# REVIEW.md sets the scope of both reviewers, so a review without it stops.
git -C "$repo" switch -q -c blank || exit 1
: > "$repo/REVIEW.md" || exit 1
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -qam blank || exit 1
STUB_LOG="$work/blank" expect claude nonzero scope 'empty'
[ ! -e "$work/blank.started" ] || problem "Claude Code launched without local scope"
printf '\357\273\277 \r\n' > "$repo/REVIEW.md" || exit 1
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -qam marker || exit 1
STUB_LOG="$work/marker" expect codex nonzero scope 'empty'
git -C "$repo" update-ref refs/remotes/origin/main HEAD || exit 1
git -C "$repo" switch -q feature || exit 1
STUB_LOG="$work/marker" expect claude nonzero none 'empty'
[ ! -e "$work/marker.started" ] || problem "reviewer accepted a byte-order mark as instructions"
git -C "$repo" update-ref refs/remotes/origin/main main || exit 1
rm "$repo/REVIEW.md"
expect claude nonzero none 'REVIEW.md is missing'
expect codex nonzero none 'claude is not installed' --agent claude
expect none nonzero none 'codex is not installed' --agent codex
expect claude nonzero none 'usage:' --agent gpt

# --- Declarations and the original report text ------------------------------------------

for agent in claude codex; do
  expect "$agent" nonzero missing 'missing changed file: app.py'
  expect "$agent" nonzero refused 'bug-review: incomplete review. Saved 0 findings'
  expect "$agent" nonzero partial 'bug-review: incomplete review. Saved 1 finding'
  for malformed in severity line imprecise missing-key wrong-type duplicate; do
    expect "$agent" nonzero "$malformed" 'format error'
  done
  expect "$agent" 0 existing 'app.py:1 — pre_existing — I cannot access my profile.'
done

docs=$(cat "$(dirname "$script")/../.github/bug-review-62.txt") || exit 1
three=$(cat "$(dirname "$script")/../.github/bug-review-63.txt") || exit 1
git -C "$repo" switch -q -c reports main || exit 1
echo docs > "$repo/README.md" || exit 1
git -C "$repo" add README.md || exit 1
revision docs
REVIEW_TEXT="$docs" receipt='bug-review: Codex 0.177.4, no findings.' expect codex 0 docs "$docs"
REVIEW_TEXT="$docs" receipt='bug-review: Claude Code 2.1.345, no findings.' expect claude 0 docs "$docs"
echo code > "$repo/app.py" || exit 1
git -C "$repo" add app.py || exit 1
revision mixed
for agent in claude codex; do
  REVIEW_TEXT="$docs" expect "$agent" nonzero docs 'missing changed file: app.py'
done
expected="$three
.github/guardrail:110 — important — The guardrail misses wrapped commands.
.claude/settings.json:43 — important — The hook path depends on the working directory.
.github/guardrail:94 — nit — Nested commands are missed."
REVIEW_TEXT="$three" receipt='bug-review: Codex 0.177.4, 3 findings.' expect codex 0 three "$expected"
REVIEW_TEXT="$three" receipt='bug-review: Claude Code 2.1.345, 3 findings.' expect claude 0 three "$expected"
git -C "$repo" switch -q feature || exit 1

# --- The time limit --------------------------------------------------------------------

# Git Bash's PID belongs to an npm shell launcher. Its Node process and child must both stop.
if command -v node >/dev/null; then
  mkdir "$work/npm"
  cat > "$work/npm/codex" <<'SH'
#!/bin/sh
exec node "$(dirname "$0")/review.js" "$@"
SH
  chmod +x "$work/npm/codex"
  cat > "$work/npm/review.js" <<'JS'
process.on('SIGTERM', () => {})
const child = require('child_process').spawn(process.execPath, ['-e', 'setTimeout(() => {}, 15000)'], {stdio: 'inherit'})
require('fs').writeFileSync(__dirname + '/pids', [process.pid, child.pid].join(' '))
JS
  SECONDS=0
  out=$(cd "$repo" && PATH="$work/npm:$bare_path" BUG_REVIEW_TIMEOUT_SECONDS=3 "$BASH" "$script" --agent codex main 2>&1) && problem "timeout passed: $out"
  case "$out" in *"timed out"*) ;; *) problem "missing timeout report: $out" ;; esac
  [ "$SECONDS" -lt 10 ] || problem "review took $SECONDS seconds with a 3-second deadline: $out"
  [ -s "$work/npm/pids" ] || problem "npm fixture did not start: $out"
  for pid in $(cat "$work/npm/pids"); do
    node -e 'try { process.kill(Number(process.argv[1]), 0) } catch (e) { if (e.code === "ESRCH") process.exit(0); throw e }
      process.exit(1)' "$pid" || problem "review process $pid survived the deadline"
  done
fi

# Stock macOS has no timeout(1): stand in one that is not found.
printf '#!/usr/bin/env bash\necho "timeout: command not found" >&2\nexit 127\n' > "$work/timer/timeout"
chmod +x "$work/timer/timeout"
expect claude 0 findings 'Claude Code 2.1.345, 2 findings'
rm "$work/timer/timeout"

# The timer's sleep ends within a second of the review; left running, it held the caller (a Codex session) open
# for 15 minutes.
: > "$work/args.sleep"
expect claude 0 slow 'no findings'
[ -s "$work/args.sleep" ] || problem "the timer never started its sleep during a 3-second review"
sleep 2
while read -r pid; do
  kill -0 "$pid" 2>/dev/null && { problem "the timer's sleep (process $pid) was still running after bug-review exited"; kill "$pid"; }
done < "$work/args.sleep"

# A fixed point is required: the default target is empty once the branch is pushed.
out=$(cd "$repo" && PATH="$work/claude:$bare_path" STUB=none "$BASH" "$script" --agent claude 2>&1) && problem "with no fixed point, it exited 0: $out"

# An independent launch reserved one commit, then another arrived before Bug started.
git -C "$repo" switch -q -c moved || exit 1
revision moved
reserved=$(git -C "$repo" rev-parse HEAD) || exit 1
pass=$(cd "$repo" && "$BASH" "$script" --begin-round "$reserved" "$base" origin/main 84 codex Comprehensive author) || exit 1
revision newer
for agent in claude codex; do
  STUB_LOG="$work/moved-$agent" BUG_REVIEW_PASS="$pass" BUG_REVIEW_HEAD="$reserved" expect "$agent" nonzero none 'expected the pinned head'
  [ ! -e "$work/moved-$agent.started" ] || problem "$agent started for a different head"
done

# One launch for the reserved range. A direct call cannot replay it with either provider.
git -C "$repo" switch -q -c rounds || exit 1
current=$(git -C "$repo" rev-parse HEAD) || exit 1
pass=$(cd "$repo" && REVIEW_SESSION_MODEL=sonnet REVIEW_SESSION_EFFORT=medium \
  "$BASH" "$script" --begin-round "$current" "$base" origin/main 85 claude Comprehensive author) || exit 1
BUG_REVIEW_PASS="$pass" BUG_REVIEW_HEAD="$current" expect claude 0 findings 'sonnet, medium requested, not confirmed), 2 findings.'
tr '\0' '\n' < "$work/args.claude" | grep -A1 -Fx -- --effort | grep -Fxq medium || problem "missing requested effort"
# A count or a hand-written Bug report cannot replace the wrapper's declaration.
gate="$(dirname "$script")/../.github/review-pass"
claim_native() {
  local axis
  for axis in Issue Standards Security; do
    (cd "$repo" && node "$gate" native "$pass" "$axis") || exit 1
  done
}
claim_native
evidence=$(node -e '
  const [id, range] = process.argv.slice(1)
  const reports = ["Issue", "Standards", "Security"].map(axis => ({
    id, range, axis, reviewer: axis + " reader", status: "complete", summary: "No findings.", findings: []
  }))
  console.log(JSON.stringify({reports, proof: "Integration tests passed."}))
' "$pass" "$base..$current") || exit 1
found=$(cd "$repo" && node "$gate" collect "$pass" <<< "$evidence") || problem "missing Bug evidence"
node -e '
  const assert = require("node:assert/strict")
  const findings = JSON.parse(process.argv[1])
  assert.deepEqual(Object.keys(findings), ["Bug.1", "Bug.2"])
  assert.equal(findings["Bug.1"].description, "x is never \"read\".")
  assert.equal(findings["Bug.2"].severity, "nit")
  assert.equal(findings["Bug.2"].endLine, 2)
' "$found" || problem "lost declared findings"
no_launch() {
  local agent=$1 out
  out=$(cd "$repo" && PATH="$work/$agent:$bare_path" STUB=none STUB_LOG="$work/again" "$BASH" "$script" --agent "$agent" main 2>&1)
  [ "$?" -eq 3 ] && [ ! -e "$work/again.started" ] || problem "expected to stop before a second $agent launch, got $out"
}
BUG_REVIEW_PASS="$pass" no_launch claude
no_launch codex
revision second
no_launch claude
no_launch codex
# Preserve a refusal without accepting an invented reason or dropping the earlier result.
git -C "$repo" switch -q -c refused || exit 1
current=$(git -C "$repo" rev-parse HEAD) || exit 1
pass=$(cd "$repo" && "$BASH" "$script" --begin-round "$current" "$base" origin/main 86 codex Comprehensive author) || exit 1
claim_native
BUG_REVIEW_PASS="$pass" expect codex nonzero guardrail 'incomplete review'
skipped_bug() {
  node -e '
    const [id, range, refusal, prior, reviewer, description] = process.argv.slice(1)
    const data = JSON.parse(prior)
    for (const item of data.reports) Object.assign(item, {id, range})
    data.reports.push({id, range, axis: "Bug", reviewer,
      status: "skipped", refusal, scope: "remaining review",
      findings: description ? [{file: "app.py", line: 1, severity: "important", description}] : []})
    console.log(JSON.stringify(data))
  ' "$pass" "$base..$current" "$1" "$evidence" "${2:-Codex 0.177.4}" "${3:-}" | (cd "$repo" && node "$gate" collect "$pass")
}
if skipped_bug 'unknown' 2>/dev/null; then problem "accepted a different refusal"; fi
found=$(skipped_bug 'A guardrail prevents further review.') || problem "lost the permitted skip"
[[ $found == *'Earlier finding.'* ]] || problem "dropped findings from a partial refusal"

git -C "$repo" switch -qc claude-refusal || exit 1
revision claude-refusal
current=$(git -C "$repo" rev-parse HEAD) || exit 1
pass=$(cd "$repo" && "$BASH" "$script" --begin-round "$current" "$base" origin/main 90 claude Comprehensive author) || exit 1
claim_native
BUG_REVIEW_PASS="$pass" expect claude nonzero guardrail 'incomplete review. Saved 1 finding.'
found=$(skipped_bug 'A guardrail prevents further review.' 'Claude Code 2.1.345') || problem "lost Claude refusal"
[[ $found == *'Earlier finding.'* ]] || problem "dropped findings from Claude refusal"

for agent in codex claude; do
  git -C "$repo" switch -qc "plain-$agent" || exit 1
  revision "plain-$agent"
  current=$(git -C "$repo" rev-parse HEAD) || exit 1
  issue=87 reviewer="Codex 0.177.4"
  if [ "$agent" = claude ]; then issue=88; reviewer="Claude Code 2.1.345"; fi
  pass=$(cd "$repo" && "$BASH" "$script" --begin-round "$current" "$base" origin/main "$issue" "$agent" Comprehensive author) || exit 1
claim_native
  BUG_REVIEW_PASS="$pass" expect "$agent" nonzero plain-refusal "Reviewer: $reviewer"
  if skipped_bug 'other' "$reviewer" 2>/dev/null; then problem "accepted unrelated refusal"; fi
  found=$(skipped_bug 'A guardrail prevents review.' "$reviewer") || problem "lost guardrail refusal from $agent"
  [ "$found" = '{}' ] || problem "invalid retained result"
done

git -C "$repo" switch -qc partial-refusal || exit 1
revision partial-refusal
current=$(git -C "$repo" rev-parse HEAD) || exit 1
pass=$(cd "$repo" && "$BASH" "$script" --begin-round "$current" "$base" origin/main 89 codex Comprehensive author) || exit 1
claim_native
reply='Saving the new setting erases the old value in app.py. A guardrail prevents further review.'
PARTIAL_REPLY="$reply" BUG_REVIEW_PASS="$pass" expect codex nonzero partial-refusal 'Reviewer: Codex 0.177.4'
if skipped_bug 'A guardrail prevents further review.' 2>/dev/null; then problem "accepted a shortened reviewer reply"; fi
found=$(skipped_bug "$reply" '' 'Saving settings loses the previous value.') || problem "could not hand off the full reply and the recorded finding"
[[ $found == *'Saving settings loses the previous value.'* ]] || problem "lost the finding before a plain refusal"

# Local status preferences must not hide an edit in a checked-out submodule.
git -C "$repo" submodule add -q "$repo" child || exit 1
git -C "$repo" config submodule.child.ignore all || exit 1
revision submodule
echo pending >> "$repo/child/app.py" || exit 1
STUB_LOG="$work/hidden" expect codex nonzero none 'clean working tree'
[ ! -e "$work/hidden.started" ] || problem "launched on a hidden submodule edit"

[ "$fail" -eq 0 ] && echo "bug-review tests: passed."
exit "$fail"
