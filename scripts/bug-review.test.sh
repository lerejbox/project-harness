#!/usr/bin/env bash
# Tests for scripts/bug-review, with claude stubbed: each case is what Claude Code returned and whether the script trusts it.
# scripts/check runs this file.
set -u
script="$(cd "$(dirname "$0")" && pwd)/bug-review"
# A git hook exports GIT_DIR and its kin; inherited, the temporary repository's git commands would change this one.
for name in $(env | sed -n 's/^\(GIT_[A-Za-z_]*\)=.*/\1/p'); do unset "$name"; done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
problem() { echo "FAIL: $*" >&2; fail=1; }

# A repo with one commit on a branch, for the review to cover.
repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" config core.autocrlf false
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "$repo" switch -q -c feature
printf 'x = 1\n' > "$repo/app.py"
git -C "$repo" add app.py
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q -m change

# The stub logs its arguments, one per line, and MSYS_NO_PATHCONV; STUB says what it returns.
mkdir -p "$work/bin"
cat > "$work/bin/claude" <<'STUB'
#!/usr/bin/env bash
[ "$1" = --version ] && { echo "2.1.345 (Claude Code)"; exit 0; }
{ printf '%s\n' "$@"; echo "MSYS_NO_PATHCONV=${MSYS_NO_PATHCONV:-}"; } > "$STUB_LOG"
echo "${CLAUDE_CODE_GIT_BASH_PATH:-}" > "$STUB_LOG.bash"
# Its output is the shape of claude -p --output-format json: one line, with the answer as an escaped string.
result() { printf '{"type":"result","is_error":false,%s"result":"%s","total_cost_usd":0.13}\n' "$1" "$2"; }
ran='"local_command":"code_review",'
case "$STUB" in
  findings) result "$ran" 'app.py:1 — important — x is never \"read\".\n\napp.py:1 — nit — name x better.' ;;
  # The built-in can put a notice before its findings.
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
  error) echo 'API error' >&2; exit 1 ;;
esac
STUB
chmod +x "$work/bin/claude"
export PATH="$work/bin:$PATH" STUB_LOG="$work/args"

# expect <exit: 0 or nonzero> <STUB> [text the output must contain]
expect() {
  local want=$1 out status
  out=$(cd "$repo" && STUB=$2 bash "$script" main 2>&1)
  status=$?
  case "$want:$status" in 0:0 | nonzero:[1-9]*) ;; *) problem "with a $2 run, expected exit $want, got $status. Output: $out" ;; esac
  [ -z "${3:-}" ] || case "$out" in *"$3"*) ;; *) problem "with a $2 run, the output lacks \"$3\". Output: $out" ;; esac
  git -C "$repo" checkout -q -- . # undo the edit case's change for the cases after it
}

expect 0 findings 'app.py:1 — important — x is never "read".'
expect 0 findings 'Claude Code 2.1.345, 2 findings'
expect 0 notice 'Claude Code 2.1.345, 1 finding.'
expect 0 listed 'open C:\new.txt, not C:\n.'
expect 0 listed '1 finding.'
expect 0 none 'Claude Code 2.1.345, no findings'
expect nonzero prose 'did not run the built-in /code-review'
expect nonzero empty 'returned nothing'
expect nonzero refused 'neither findings nor "(none)"'
expect nonzero edit 'changed files'
expect nonzero error 'exited 1'

# The guards reach Claude Code exactly as approved, and --fix never does.
STUB=none bash -c "cd '$repo' && bash '$script' main" >/dev/null 2>&1
want='-p
/code-review low main...HEAD
--permission-mode
default
--strict-mcp-config
--output-format
json
MSYS_NO_PATHCONV=1'
[ "$(cat "$work/args")" = "$want" ] || problem "claude got these arguments instead of the approved ones:
$(cat "$work/args")"

# On Windows, Claude Code finds Git Bash only where it expects Git to be installed; without it, every hook
# and git command in the review fails. The script hands it the Git Bash it runs in.
if command -v cygpath >/dev/null 2>&1; then
  [ "$(cat "$work/args.bash")" = "$(cygpath -w "$BASH")" ] || problem "claude got CLAUDE_CODE_GIT_BASH_PATH=$(cat "$work/args.bash"), not this Git Bash: $(cygpath -w "$BASH")"
fi

# Stock macOS has no timeout(1): stand in one that is not found.
printf '#!/usr/bin/env bash\necho "timeout: command not found" >&2\nexit 127\n' > "$work/bin/timeout"
chmod +x "$work/bin/timeout"
expect 0 findings 'Claude Code 2.1.345, 2 findings'
rm "$work/bin/timeout"

# A fixed point is required: the default target is empty once the branch is pushed.
out=$(cd "$repo" && STUB=none bash "$script" 2>&1) && problem "with no fixed point, it exited 0: $out"

[ "$fail" -eq 0 ] && echo "bug-review tests: passed."
exit "$fail"
