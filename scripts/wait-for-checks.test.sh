#!/usr/bin/env bash
# Tests for scripts/wait-for-checks. Run: bash scripts/wait-for-checks.test.sh
# Runs offline with a stubbed gh and a shortened deadline.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
wait_for_checks="$here/scripts/wait-for-checks"
stub=$(mktemp -d) || exit 1
trap 'rm -rf "$stub"' EXIT
. "$here/.github/offline.sh" "$stub" || exit 1
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

# gh pr checks: --json prints STUB_CHECKS (bucket, name, link, workflow per line, tab-separated, as the
# script's --jq asks); --watch exits with STUB_WATCH_EXIT.
# The head commit's workflow runs print STUB_RUNS (workflow id, created at, conclusion, name, link, path, event per line).
cat > "$stub/gh" <<'STUB' || exit 1
#!/usr/bin/env bash
case "$*" in
  "pr checks 5 --watch"*)
    if [ -n "$PENDING_TRACE" ]; then
      echo watch >> "$PENDING_TRACE"
      # No check ever completes. Fail the fixture safely if the deadline breaks.
      while [ "$SECONDS" -lt 10 ]; do command -p sleep 1; done
      echo overrun >> "$PENDING_TRACE"
    fi
    exit "${STUB_WATCH_EXIT:-0}" ;;
  "pr checks 5 --json"*)
    [ -z "$PENDING_TRACE" ] || echo read >> "$PENDING_TRACE"
    [ -z "${STUB_ERROR:-}" ] || { echo "$STUB_ERROR" >&2; exit 1; }
    printf '%b' "${STUB_CHECKS:-}" ;;
  "pr view 5 --json headRefOid"*) echo abc123 ;;
  "api repos/{owner}/{repo}/actions/runs?head_sha=abc123"*) printf '%b' "${STUB_RUNS:-}"
    [ -n "${NO_CHECK_RUN:-}" ] || printf '9\t2026-12-16T10:00:00Z\tsuccess\tCheck\thttps://example.com/1\t.github/workflows/check.yml\tpull_request\n' ;;
  *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$stub/sleep" || exit 1
chmod +x "$stub/gh" "$stub/sleep" || exit 1
export PATH="$stub:$PATH"
offline_tools "$stub" gh sleep || exit 1

run() { bash "$wait_for_checks" 5 2>&1; }

# A permanently pending check gets one final status read within the overall deadline.
SECONDS=0
out=$(PENDING_TRACE="$stub/trace" WAIT_FOR_CHECKS_TIMEOUT_SECONDS=4 STUB_CHECKS='pending\tLint\turl\tLint\n' run) &&
  fail "a timed-out watch passed: $out"
[ "$SECONDS" -lt 7 ] && [ "$(cat "$stub/trace")" = $'read\nwatch\nread' ] &&
  echo "$out" | grep -q 'pending: Lint' || fail "deadline missed or wrong final status: $out"

# Every check passed.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\npass\tHarness\thttps://example.com/2\n' run) \
  || fail "all checks passed, yet it exited non-zero: $out"
echo "$out" | tail -1 | grep -q "2 checks passed" || fail "all passed: the last line is not the verdict: $(echo "$out" | tail -1)"

# One check failed: a non-zero exit, the check's name and link, and the verdict on the last line,
# so a reader of trimmed output (| tail -1) still sees the failure.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\nfail\tHarness\thttps://example.com/2\n' run) \
  && fail "a check failed, yet it exited 0: $out"
echo "$out" | grep -q "Harness.*https://example.com/2" || fail "it did not name the failed check and its link: $out"
echo "$out" | tail -1 | grep -q "1 of 2 checks failed: Harness" || fail "one failed: the last line is not the verdict: $(echo "$out" | tail -1)"

# A cancelled check counts as failed.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='cancel\tCheck\thttps://example.com/1\tCheck\n' run) && fail "a cancelled check exited 0: $out"

# No checks ever reported: a failure, not a pass.
out=$(STUB_CHECKS='' run) && fail "no checks reported, yet it exited 0: $out"
echo "$out" | tail -1 | grep -qi "no checks" || fail "no checks: the last line does not say so: $out"

# A check still pending after --watch returns (it stopped early, or a check registered late)
# is not a pass.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\npending\tHarness\thttps://example.com/2\n' run) \
  && fail "a check still pending, yet it exited 0: $out"
echo "$out" | tail -1 | grep -q "pending: Harness" || fail "pending: the last line does not name the pending check: $(echo "$out" | tail -1)"

# gh's own error (a wrong number, signed out) is shown, not turned into a wait and a guess.
out=$(STUB_ERROR="HTTP 401: Bad credentials" run) && fail "gh failed, yet it exited 0: $out"
echo "$out" | grep -q "Bad credentials" || fail "it hid gh's error: $out"

# A third-party pass alone, unknown states and a skipped Check cannot certify this pull request.
unverified() {
  local out
  out=$(STUB_CHECKS="$1" run) && fail "incomplete checks passed: $1"
  echo "$out" | grep -q "$2" || fail "expected $2 for $1: $out"
}
NO_CHECK_RUN=1 STUB_RUNS='8\t2026-12-16T10:00:00Z\tsuccess\tCheck\turl\t.github/workflows/other.yml\tpull_request\n' unverified 'pass\tCheck\turl\tCheck\n' 'unavailable'
unverified 'pass\tScanner\turl\n' 'unavailable'
unverified 'pass\tCheck\turl\tCheck\nunknown\tScanner\turl\n' 'unknown'
unverified 'skipping\tCheck\turl\tCheck\npass\tCheck\turl\tOther\n' 'unavailable'
out=$(STUB_CHECKS='pass\tCheck\turl\tCheck\npass\t0\turl\n' run) || fail "a job named 0 failed: $out"

# A skipped check is not counted as passed.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\nskipping\tDeploy\thttps://example.com/3\n' run) \
  || fail "a skipped check made it exit non-zero: $out"
echo "$out" | tail -1 | grep -q "1 check passed, 1 skipped" || fail "skipped: the verdict counts it wrongly: $(echo "$out" | tail -1)"

# A failed GitHub Actions check comes with the command that shows its log.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='fail\tCheck\thttps://github.com/o/r/actions/runs/123/job/456\tCheck\n' run)
echo "$out" | grep -qF "gh run view 123 --log-failed" || fail "it did not give the failed check's log command: $out"

# A workflow that fails at startup, such as one GitHub's Actions policy blocks, reports no check at all,
# so the checks that did report can all pass: it still fails, naming the workflow and its link.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\n' STUB_RUNS='7\t2026-12-15T10:00:00Z\tsuccess\tCheck\thttps://github.com/o/r/actions/runs/788\n8\t2026-12-15T10:00:01Z\tstartup_failure\tHarness\thttps://github.com/o/r/actions/runs/789\n' run) \
  && fail "a workflow failed to start, yet it exited 0: $out"
echo "$out" | grep -q "Harness.*https://github.com/o/r/actions/runs/789" || fail "it did not name the workflow that failed to start: $out"
echo "$out" | tail -1 | grep -q "1 workflow failed to start: Harness" || fail "startup failure: the last line is not the verdict: $(echo "$out" | tail -1)"

# Only each workflow's newest run counts: a startup failure a later run of that workflow replaced is over.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\tCheck\npass\tHarness\thttps://example.com/2\n' STUB_RUNS='8\t2026-12-15T10:00:01Z\tstartup_failure\tHarness\thttps://github.com/o/r/actions/runs/789\n8\t2026-12-16T09:00:00Z\tsuccess\tHarness\thttps://github.com/o/r/actions/runs/900\n' run) \
  || fail "an older run failed to start but a newer one passed, yet it exited non-zero: $out"

# No pull request number: usage, not a pass.
out=$(bash "$wait_for_checks" 2>&1) && fail "no pull request number, yet it exited 0"

if [ "$failures" -ne 0 ]; then
  echo "wait-for-checks.test.sh: $failures failed." >&2
  exit 1
fi
echo "wait-for-checks.test.sh: all passed."
