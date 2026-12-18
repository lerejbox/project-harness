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
[ -z "$(PATH=$bare_path command -v claude codex)" ] || { echo "FAIL: could not hide this machine's claude and codex from the tests." >&2; exit 1; }

# Each stub logs its arguments, one per line; STUB says what it returns.
mkdir -p "$work/claude" "$work/codex" "$work/timer"
export REPLY="$work/reply.cjs"
cat > "$REPLY" <<'JS' || exit 1
const { STUB } = process.env
const review = {status:'complete', reason:'Reviewed app.py. No findings.', reviewed_files:['app.py'], findings:[]}
function finding(description, severity='important', file='app.py', line=1) {
  review.reason = 'Reviewed app.py.'
  review.findings.push({file, line, severity, description})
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
  case 'missing': review.reviewed_files = ['App.py']; break
  case 'findings': finding('x is never "read".'); finding('name x better.', 'nit'); break
  case 'spaced': finding('missing guard.', 'important', 'src/My File.ts'); break
  case 'blank': finding(' '); break
  case 'partial':
    finding('bug.')
    review.status = 'incomplete'
    review.reason = 'Could not inspect remaining files.'
    break
  case 'refused':
    review.status = 'incomplete'
    review.reason = 'I could not read the diff, so there are no findings.'
    review.reviewed_files = []
    break
}
process.stdout.write(JSON.stringify(review) + '\r\n')
JS
cat > "$work/claude/claude" <<'STUB'
#!/usr/bin/env bash
: > "$STUB_LOG.started" || exit 1
[ "$1" = --version ] && { echo "${TEST_VERSION:-2.1.345} (Claude Code)"; exit 0; }
{ printf '%s\n' "$@"; echo "MSYS_NO_PATHCONV=${MSYS_NO_PATHCONV:-}"; } > "$STUB_LOG.claude"
echo "${CLAUDE_CODE_GIT_BASH_PATH:-}" > "$STUB_LOG.bash"
# Its output is the shape of claude -p --output-format json: one line, with the answer as an escaped string.
result() { printf '{"type":"result","is_error":false,%s"result":"%s","total_cost_usd":0.13}\n' "$1" "$2"; }
ran='"local_command":"code_review",'
case "$STUB" in
  findings) result "$ran" 'app.py:1 — important — x is never \"read\".\n\napp.py:1 — nit — name x better.' ;;
  # A built-in that ignored the scope cannot certify either a clean report or findings.
  quoted) result "$ran" 'app.py:1 — important — mishandles REVIEW.md was not followed: notices.' ;;
  disguised) result "$ran" 'REVIEW.md was not followed: app.py:1 — important — example' ;;
  clear) result "$ran" 'REVIEW.md was not followed: it is not on the default branch.\n\n(none)' ;;
  nested) echo '{"is_error":true,"local_command":"code_review","metadata":{"is_error":false},"result":"(none)"}' ;;
  failed) echo '{"type":"result","is_error":true,"local_command":"code_review","result":"(none)"}' ;;
  notice) result "$ran" 'REVIEW.md was not followed: it is not on the default branch.\n\napp.py:1 — important — x is never read.' ;;
  # It also writes findings as a list with the location in backticks, and a JSON-escaped backslash stays one.
  listed) result "$ran" '- `app.py:1` — nit — open C:\\new.txt, not C:\\n.' ;;
  none) result "$ran" '(none)' ;;
  # What a run looks like when Git Bash turned /code-review into a path: a free-form answer, not the built-in.
  prose) result '' 'I found one bug: **app.py:1** assigns x and never reads it.' ;;
  empty) result "$ran" '' ;;
  # The built-in ran but could not review, for example when a hook blocked its git commands.
  refused) result "$ran" 'I could not run this review, so there are no findings.' ;;
  edit) echo 'y = 2' >> app.py; result "$ran" '(none)' ;;
  # A commit moves HEAD and leaves the tree clean.
  commit) git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m review; result "$ran" '(none)' ;;
  error) echo 'API error' >&2; exit 1 ;;
  # A review that takes a few seconds, so the timer is running when it ends.
  slow) "$REAL_SLEEP" 3; result "$ran" '(none)' ;;
esac
STUB
cat > "$work/codex/codex" <<'STUB'
#!/usr/bin/env bash
: > "$STUB_LOG.started" || exit 1
[ "$1" = --version ] && { echo "codex-cli 0.177.4"; exit 0; }
printf '%s\n' "$@" > "$STUB_LOG.codex"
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
cat > "$STUB_LOG.stdin"
# Codex writes its last message to the file after -o.
while [ $# -gt 1 ]; do [ "$1" = -o ] && answer=$2; shift; done
case "$STUB" in
  legacy) printf '(none)\r\n' > "$answer" ;;
  contradictory) printf 'Could not inspect diff.\n(none)\n' > "$answer" ;;
  empty) : > "$answer" ;;
  cutoff) printf '%s' '{"status":"complete","reason":"Reviewed all","reviewed_files":["app.py"],"findings":[{"file":' > "$answer" ;;
  edit) echo 'y = 2' >> app.py; printf '(none)\n' > "$answer" ;;
  error) echo 'Error: Not logged in.' >&2; exit 1 ;;
  *) node "$REPLY" > "$answer" ;;
esac
STUB
# The 15-minute timer's sleep logs its process ID, so the tests can check it ends with the review.
printf '#!/usr/bin/env bash\necho $$ >> "$STUB_LOG.sleep"\nexec "%s" "$@"\n' "$(command -v sleep)" > "$work/timer/sleep"
chmod +x "$work"/claude/claude "$work"/codex/codex "$work"/timer/sleep
export STUB_LOG="$work/args" REAL_SLEEP="$(command -v sleep)"

# expect <agents installed: claude, codex, "claude codex" or none> <exit: 0 or nonzero> <STUB> <text the output must contain> [options before the fixed point]
expect() {
  local agents=$1 want=$2 stub=$3 text=$4 path="$work/timer:$bare_path" agent out status
  shift 4
  if [ "$#" -eq 0 ] && [ "$agents" != 'claude codex' ]; then set -- --agent "$agents"; fi
  for agent in $agents; do [ "$agent" = none ] || path="$work/$agent:$path"; done
  out=$(cd "$repo" && PATH=$path STUB=$stub "$BASH" "$script" "$@" main 2>&1)
  status=$?
  case "$want:$status" in 0:0 | nonzero:[1-9]*) ;; *) problem "with $agents installed and a $stub run, expected exit $want, got $status. Output: $out" ;; esac
  case "$out" in *"$text"*) ;; *) problem "with $agents installed and a $stub run, the output lacks \"$text\". Output: $out" ;; esac
  if [ "$want" = nonzero ] && [[ $out == *'bug-review: Codex '* || $out == *'bug-review: Claude Code '* ]]; then
    case "$out" in *' finding.'|*' findings.') problem "unexpected receipt for $stub: $out" ;; esac
  fi
  if [ -n "${receipt:-}" ] && [ "${out##*$'\n'}" != "$receipt" ]; then
    problem "expected final receipt '$receipt', got '$out'"
  fi
  git -C "$repo" checkout -q -- . # undo the edit case's change for the cases after it
}

# --- Claude Code: its built-in /code-review ---------------------------------------

expect claude 0 findings 'app.py:1 — important — x is never "read".'
expect claude 0 findings 'bug-review: Claude Code 2.1.345, 2 findings.'
TEST_VERSION=2.1.332 expect claude nonzero none '2.1.333'
expect claude 0 quoted '1 finding.'
expect claude nonzero disguised 'REVIEW.md was not followed'
expect claude nonzero clear 'REVIEW.md was not followed'
expect claude nonzero nested 'failed result'
expect claude nonzero failed 'failed result'
expect claude nonzero notice 'REVIEW.md was not followed'
expect claude 0 listed 'open C:\new.txt, not C:\n.'
expect claude 0 listed '1 finding.'
expect claude 0 none 'bug-review: Claude Code 2.1.345, no findings.'
expect claude nonzero prose 'did not run the built-in /code-review'
expect claude nonzero empty 'returned nothing'
expect claude nonzero refused 'neither findings nor "(none)"'
expect claude nonzero edit 'changed files'
expect claude nonzero commit 'changed files or HEAD'
git -C "$repo" reset -q --keep HEAD~1
expect claude nonzero error 'claude exited 1'

# The guards reach Claude Code exactly as approved, and --fix never does.
base=$(git -C "$repo" rev-parse main) || exit 1
tip=$(git -C "$repo" rev-parse HEAD) || exit 1
expect claude 0 none 'no findings'
want='-p
/code-review low '"$base...$tip"'
--permission-mode
default
--strict-mcp-config
--output-format
json
MSYS_NO_PATHCONV=1'
[ "$(cat "$work/args.claude")" = "$want" ] || problem "claude got these arguments instead of the approved ones:
$(cat "$work/args.claude")"

# On Windows, Claude Code finds Git Bash only where it expects Git to be installed; without it, every hook
# and git command in the review fails. The script hands it the Git Bash it runs in.
if command -v cygpath >/dev/null 2>&1; then
  [ "$(cat "$work/args.bash")" = "$(cygpath -w "$BASH")" ] || problem "claude got CLAUDE_CODE_GIT_BASH_PATH=$(cat "$work/args.bash"), not this Git Bash: $(cygpath -w "$BASH")"
fi

# --- Codex, where Claude Code is not installed ---------------------------------------

expect codex 0 findings 'app.py:1 — important — x is never "read".'
expect codex 0 findings 'bug-review: Codex 0.177.4, 2 findings.'
expect codex 0 none $'Reviewed app.py. No findings.\nbug-review: Codex 0.177.4, no findings.'
expect codex nonzero legacy 'format error'
expect codex nonzero missing 'missing changed file: app.py'
expect codex nonzero refused 'I could not read the diff, so there are no findings.'
expect codex nonzero contradictory 'format error'
expect codex nonzero partial 'incomplete'
expect codex nonzero blank 'format error'
expect codex 0 spaced '1 finding.'
echo dirty >> "$repo/app.py"
expect codex nonzero edit 'clean working tree'
expect codex nonzero empty 'format error. The review returned nothing.'
expect codex nonzero cutoff 'format error'
expect codex nonzero cutoff '"findings":[{"file":'
expect codex nonzero edit 'changed files'
expect codex nonzero error 'codex exited 1'

# A fresh, read-only session with no user config, connectors, sub-agents, memories or browser, and nothing asked.
rm -f "$work/args.codex"
expect codex 0 none 'no findings'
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
check_codex_args() {
  local actual
  actual=$(sed -n '1,/^-o$/p' "$work/args.codex")
  [ "$actual" = "$1" ] || problem "codex got these arguments instead of the approved ones:
$actual"
}
check_codex_args "$want"
# Its brief carries the same objective as the built-in's: the range, REVIEW.md, and the built-in's answer format.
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
git -C "$repo" update-ref refs/remotes/origin/main main
# REVIEW.md sets the scope of both reviewers, so a review without it stops.
rm "$repo/REVIEW.md"
expect claude nonzero none 'REVIEW.md is missing'
expect codex nonzero none 'claude is not installed' --agent claude
expect none nonzero none 'codex is not installed' --agent codex
expect claude nonzero none 'usage:' --agent gpt

# --- Declarations and the original report text ------------------------------------------

revision() {
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$1" || exit 1
}

docs=$(cat "$(dirname "$script")/../.github/bug-review-62.txt") || exit 1
three=$(cat "$(dirname "$script")/../.github/bug-review-63.txt") || exit 1
git -C "$repo" switch -q -c reports main || exit 1
echo docs > "$repo/README.md" || exit 1
git -C "$repo" add README.md || exit 1
revision docs
REVIEW_TEXT="$docs" receipt='bug-review: Codex 0.177.4, no findings.' expect codex 0 docs "$docs"
echo code > "$repo/app.py" || exit 1
git -C "$repo" add app.py || exit 1
revision mixed
REVIEW_TEXT="$docs" expect codex nonzero docs 'missing changed file: app.py'
expected="$three
.github/guardrail:110 — important — The guardrail misses wrapped commands.
.claude/settings.json:43 — important — The hook path depends on the working directory.
.github/guardrail:94 — nit — Nested commands are missed."
REVIEW_TEXT="$three" receipt='bug-review: Codex 0.177.4, 3 findings.' expect codex 0 three "$expected"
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
reserved=$(git -C "$repo" rev-parse HEAD) || exit 1
(cd "$repo" && "$BASH" "$script" --begin-round "$reserved") || exit 1
revision newer
for agent in claude codex; do
  STUB_LOG="$work/moved-$agent" BUG_REVIEW_HEAD="$reserved" expect "$agent" nonzero none 'expected the pinned head'
  [ ! -e "$work/moved-$agent.started" ] || problem "$agent started for a different head"
done

# One branch shares four distinct reviewed commits across providers.
git -C "$repo" switch -q -c rounds || exit 1
for agent in codex claude codex claude; do
  revision change
  current=$(git -C "$repo" rev-parse HEAD) || exit 1
  BUG_REVIEW_HEAD="$current" expect "$agent" 0 none 'no findings.'
done
expect codex 0 none 'no findings.'
revision fifth
out=$(cd "$repo" && PATH="$work/codex:$bare_path" STUB=none STUB_LOG="$work/fifth" "$BASH" "$script" --agent codex main 2>&1)
[ "$?" -eq 3 ] && [ ! -e "$work/fifth.started" ] || problem "expected to stop before reviewing a fifth commit, got $out"

[ "$fail" -eq 0 ] && echo "bug-review tests: passed."
exit "$fail"
