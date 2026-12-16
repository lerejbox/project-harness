#!/usr/bin/env bash
# Tests for scripts/scan-code: what it compares the branch with, and what it reports.
# scripts/check runs this file. Each case runs it in a fresh clone of a throwaway origin.
# The stub cases run everywhere; the cases with a planted flaw need the real semgrep, which CI installs.
set -u
# setup.test.sh runs scripts/check in projects it sets up, with semgrep stubbed: these cases need no second run there.
[ -n "${HARNESS_SETUP_TESTING:-}" ] && exit 0
scan="$(cd "$(dirname "$0")" && pwd)/scan-code"
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.autocrlf GIT_CONFIG_VALUE_0=false
# CI sets BASE_REF for scripts/check; each case below sets its own.
unset BASE_REF

# The origin's default branch, main, already holds a flaw: only what the branch adds counts.
git init -q -b main "$tmp/seed"
printf 'import subprocess\n\n\ndef old(cmd):\n    subprocess.call(cmd, shell=True)\n' > "$tmp/seed/old.py"
git -C "$tmp/seed" add -A && git -C "$tmp/seed" commit -qm seed
git clone -q --bare "$tmp/seed" "$tmp/origin.git"

# new_branch: a fresh clone of origin, on a new branch "feature".
new_branch() { rm -rf "$tmp/work"; git clone -q "$tmp/origin.git" "$tmp/work" && git -C "$tmp/work" switch -qc feature; }
# commit <file> <content>: one commit on the branch.
commit() { printf '%s\n' "$2" > "$tmp/work/$1"; git -C "$tmp/work" add -A && git -C "$tmp/work" commit -qm "$1"; }
run() { (cd "$tmp/work" && bash "$scan") 2>&1; }

# --- With a stub semgrep, which records its arguments and exits with SEMGREP_STUB_EXIT ---

stub="$tmp/stub"
mkdir -p "$stub"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "$SEMGREP_ARGS"\nexit "${SEMGREP_STUB_EXIT:-0}"\n' > "$stub/semgrep"
chmod +x "$stub/semgrep"
export SEMGREP_ARGS="$tmp/semgrep-args"
run_stub() { # exit status for the stub
  (cd "$tmp/work" && PATH="$stub:$PATH" SEMGREP_STUB_EXIT=$1 bash "$scan") 2>&1
}

# main moved on after the branch left it: the baseline is the commit the branch left from, not main's tip.
new_branch
fork=$(git -C "$tmp/work" rev-parse HEAD)
commit app.py "print('hello')"
git -C "$tmp/seed" commit -q --allow-empty -m "main moves on" && git -C "$tmp/seed" push -q "$tmp/origin.git" main
git -C "$tmp/work" fetch -q
out=$(run_stub 0) || fail "semgrep exited 0, yet it failed: $out"
grep -qx -- "--baseline-commit=$fork" "$SEMGREP_ARGS" || fail "the baseline is not the commit the branch left main from ($fork): $(cat "$SEMGREP_ARGS")"
grep -qx -- "--error" "$SEMGREP_ARGS" || fail "semgrep was run without --error, so a finding would not fail: $(cat "$SEMGREP_ARGS")"
grep -qx -- "--metrics=off" "$SEMGREP_ARGS" || fail "semgrep was run with its metrics on: $(cat "$SEMGREP_ARGS")"

# A finding (semgrep exits 1) fails and says what to do.
out=$(run_stub 1)
status=$?
[ "$status" -eq 1 ] || fail "semgrep reported a finding, yet it exited $status: $out"
echo "$out" | grep -q "nosemgrep" || fail "a finding: it did not say how to handle one: $out"
# Semgrep failing to run (exit 7: a ruleset it could not load) passes its exit status through and says so.
out=$(run_stub 7)
status=$?
[ "$status" -eq 7 ] || fail "semgrep exited 7, yet it exited $status: $out"
echo "$out" | grep -q "could not finish" || fail "semgrep failed to run: it did not say so: $out"

# BASE_REF names the default branch where origin/HEAD is not set, as in CI's checkout.
git -C "$tmp/work" remote set-head origin -d
out=$(BASE_REF=main run_stub 0) || fail "with BASE_REF=main it failed: $out"
# With neither, it fails and says how to set the base.
out=$(run_stub 0) && fail "no base to compare with, yet it exited 0: $out"
echo "$out" | grep -q "git remote set-head origin --auto" || fail "no base: it did not say how to set one: $out"

# Both refs exist, but a shallow clone may have no common ancestor.
git -C "$tmp/work" switch -q --orphan unrelated || exit 1
commit unrelated.py "pass"
out=$(BASE_REF=main run_stub 0) && fail "unrelated histories passed"
echo "$out" | grep -q "common ancestor" || fail "the scan misdiagnosed unrelated histories: $out"

# --- With the real semgrep ---

if command -v semgrep >/dev/null 2>&1; then
  # A branch that adds a known flaw fails, naming the file and the rule.
  new_branch
  commit app.py "$(printf 'import subprocess\n\n\ndef run(user_input):\n    subprocess.call(user_input, shell=True)')"
  out=$(run) && fail "the branch adds subprocess.call(..., shell=True), yet it exited 0: $out"
  echo "$out" | grep -q "app.py" || fail "it did not name the file with the finding: $out"
  echo "$out" | grep -q "subprocess-shell-true" || fail "it did not name the rule: $out"
  # Removing the flaw makes it pass.
  commit app.py "print('hello')"
  out=$(run) || fail "the flaw was removed, yet it failed: $out"

  # A flaw already on main is baselined: a branch that edits its file still passes.
  new_branch
  printf '\n\ndef other():\n    return 1\n' >> "$tmp/work/old.py"
  git -C "$tmp/work" commit -qam "edit old.py"
  out=$(run) || fail "the only finding was already on main, yet it failed: $out"
else
  echo "note: semgrep is not installed here, so scan-code was tested with a stub only. CI runs it for real." >&2
fi

[ "$failures" -eq 0 ] && echo "scan-code tests: passed."
exit "$failures"
