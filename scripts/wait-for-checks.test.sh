#!/usr/bin/env bash
# Tests for scripts/wait-for-checks. Run: bash scripts/wait-for-checks.test.sh
# gh and sleep are stubbed, so it runs offline and at once.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
wait_for_checks="$here/scripts/wait-for-checks"
stub=$(mktemp -d)
trap 'rm -rf "$stub"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

# gh pr checks: --json prints STUB_CHECKS (bucket, name, link, workflow per line, tab-separated, as the
# script's --jq asks); --watch exits with STUB_WATCH_EXIT.
# The head commit's workflow runs print STUB_RUNS (workflow id, created at, conclusion, name, link, path, event per line).
cat > "$stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$1 $2" >> "$TRACE"
if [ "$STALL" = yes ] && [ "$1 $2" = 'pr checks' ] && [ ! -e "$TRACE.once" ]; then
  touch "$TRACE.once"
  /bin/sleep 5
  echo 'stalled read completed' >> "$TRACE"
fi
if [ "$1 $2" = "$TEMP_READ" ]; then
  if [ "$ALWAYS" = yes ] || [ ! -e "$TRACE.once" ]; then
    touch "$TRACE.once"
    echo 'partial response'
    echo 'HTTP 503: Service Unavailable' >&2
    exit 1
  fi
fi
case "$*" in
  "pr checks 5 --watch"*)
    if [ "$WATCH_ERROR" ] && { [ "$WATCH_ERROR" = yes ] || [ ! -e "$TRACE.once" ]; }; then
      touch "$TRACE.once"
      echo 'HTTP 502' >&2
      exit 1
    fi
    exit "${STUB_WATCH_EXIT:-0}" ;;
  "pr checks 5 --json"*)
    if [ "$SECOND_CHECKS" ]; then
      if [ -e "$TRACE.read" ]; then printf '%b' "$SECOND_CHECKS"; exit 0; fi
      touch "$TRACE.read"
    fi
    [ -z "${STUB_ERROR:-}" ] || { echo "$STUB_ERROR" >&2; exit 1; }
    printf '%b' "${STUB_CHECKS:-}" ;;
  "api repos/{owner}/{repo}/pulls/5 --jq"*) printf 'issue-5\t%s\t2026-12-01T12:00:00Z\n' "$(printf '%b\n' "$COMMITS" | grep -c .)" ;;
  "api repos/{owner}/{repo}/pulls/5/commits?per_page=100 --paginate"*) printf '%b\n' "$COMMITS" ;;
  "api --method GET repos/{owner}/{repo}/actions/runs -f branch=issue-5 -f event=push -F per_page=100 --paginate"*)
    printf '%b' "${PUSHES:-0}" ;;
  "api --method GET repos/{owner}/{repo}/actions/runs -f branch=issue-5 -f event=pull_request -F per_page=100 --paginate"*)
    [ -z "${HISTORY_ERROR:-}" ] || exit 1
    if [ -n "${RERUNS:-}" ]; then
      printf '3\n5\taaa\t71\t2\tsuccess\n5\tbbb\t72\t2\tsuccess\n5\tabc123\t73\t1\tfailure\n'
    elif [ -n "$MIXED" ]; then
      printf '3\n5\taaa\t71\t1\tsuccess\n5\tbbb\t72\t1\tsuccess\n5\tabc123\t73\t1\tfailure\n'
    else
      printf '%b' "${HISTORY:-}" | awk -F '\t' 'NF == 2 { print $0 "\t" NR "\t1\tfailure"; next } { print }'
    fi ;;
  "api repos/{owner}/{repo}/actions/runs/7"[12]"/attempts/1 "*) echo failure ;;
  "api repos/{owner}/{repo}/commits/ccc/check-runs?"*)
    if [[ $* == *".app.slug"* ]]; then echo https://github.com/o/r/actions/runs/87/job/1; else echo failure; fi ;;
  "api repos/{owner}/{repo}/actions/runs/87 "*) printf 'workflow_dispatch\tissue-5\n' ;;
  "api repos/{owner}/{repo}/commits/aaa/check-runs?filter=all&per_page=100 --paginate"*) echo https://github.com/o/r/actions/runs/88/job/1 ;;
  "api repos/{owner}/{repo}/actions/runs/88 "*) printf 'push\tissue-5\n' ;;
  "api repos/{owner}/{repo}/commits/bbb/statuses?per_page=100 --paginate"*) printf 'success\nerror\n' ;;
  "api repos/{owner}/{repo}/commits/"*) exit 0 ;;
  "pr view 5 --json headRefOid"*) echo abc123 ;;
  "api repos/{owner}/{repo}/actions/runs?head_sha=abc123"*) printf '%b' "${STUB_RUNS:-}"
    [ -n "${NO_CHECK_RUN:-}" ] || printf '9\t2026-12-16T10:00:00Z\tsuccess\tCheck\thttps://example.com/1\t.github/workflows/check.yml\tpull_request\n' ;;
  *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "sleep $1" >> "$TRACE"\n' > "$stub/sleep"
chmod +x "$stub/gh" "$stub/sleep"

export COMMITS=abc123
export TRACE="$stub/trace"
run() { : > "$TRACE"; rm -f "$TRACE.once" "$TRACE.read"; PATH="$stub:$PATH" bash "$wait_for_checks" 5 2>&1; }

# Only the failed read repeats, once, after 30 seconds. Discard the partial first response.
out=$(TEMP_READ='pr view' STUB_CHECKS='pass\tCheck\turl\tCheck\n' run) || fail "temporary read failed: $out"
[ "$(grep -c '^pr view$' "$TRACE")" = 2 ] && [ "$(grep -c '^sleep 30$' "$TRACE")" = 1 ] &&
  [ "$(tail -4 "$TRACE" | head -3)" = $'pr view\nsleep 30\npr view' ] || fail "unexpected retry sequence: $(cat "$TRACE")"
out=$(TEMP_READ='pr checks' ALWAYS=yes run)
[ "$?" = 3 ] && [ "$(cat "$TRACE")" = $'pr checks\nsleep 30\npr checks' ] ||
  fail "temporary error did not stop after one retry: $out $(cat "$TRACE")"

out=$(WATCH_ERROR=yes STUB_CHECKS='pending\tLint\turl\tLint\n' run)
[ "$?" = 3 ] && [ "$(grep -c '^sleep 30$' "$TRACE")" = 1 ] ||
  fail "a failing watch received more than one retry: $out $(cat "$TRACE")"

# A recovered watch can report a failed check. A cancelled watch cannot certify success.
out=$(WATCH_ERROR=once STUB_WATCH_EXIT=1 STUB_CHECKS='pending\tCheck\turl\tCheck\n' \
  SECOND_CHECKS='fail\tCheck\turl\tCheck\n' HISTORY='1\n5\tabc123\n' run)
[ "$?" = 1 ] && echo "$out" | grep -q '1 distinct failed' || fail "retry masked verified failure: $out"
out=$(STUB_WATCH_EXIT=2 STUB_CHECKS='pending\tCheck\turl\tCheck\n' SECOND_CHECKS='pass\tCheck\turl\tCheck\n' run)
[ "$?" = 3 ] || fail "unexplained watch cancellation passed: $out"

# Shorten the real deadline. A stuck read must leave room for exactly one final snapshot.
out=$(WAIT_FOR_CHECKS_TIMEOUT_SECONDS=3 STALL=yes STUB_CHECKS='pending\tLint\turl\tLint\n' run)
[ "$?" = 3 ] && [ "$(cat "$TRACE")" = $'pr checks\npr checks' ] &&
  echo "$out" | grep -q 'pending: Lint' || fail "deadline did not bound the read and report pending checks: $out $(cat "$TRACE")"

# A second check can register after Check passes. Include it in the verdict.
out=$(STUB_CHECKS='pass\tCheck\turl\tCheck\n' SECOND_CHECKS='pass\tCheck\turl\tCheck\npending\tLint\turl\tLint\n' run)
[ "$?" = 3 ] && echo "$out" | grep -q 'pending: Lint' || fail "late check missed: $out"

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

# Only a verified failure below the limit permits a fix. Count each SHA once across workflows.
expect_exit() {
  local out status
  out=$(run)
  status=$?
  [ "$status" -eq "$1" ] || fail "expected exit $1, got $status: $out"
  echo "$out" | tail -1 | grep -q "$2" || fail "expected $2 on last line: $out"
}
failed_check='fail\tCheck\turl\tCheck\n'
other_failure='pass\tCheck\turl\tCheck\nfail\tLint\turl\tLint\n'
# Each page gives the total followed by PR number and failed head SHA per run.
two='3\n5\taaa\n5\taaa\n5\tabc123\n'
three='3\n5\taaa\n5\tbbb\n5\tabc123\n'
STUB_CHECKS=$failed_check HISTORY=$two expect_exit 1 '2 distinct failed revisions'
STUB_CHECKS=$failed_check HISTORY=$three expect_exit 3 '3 distinct failed revisions.*stop'
STUB_CHECKS=$other_failure HISTORY=$three expect_exit 3 '3 distinct failed revisions.*stop'
STUB_CHECKS=$other_failure HISTORY='3\n4\taaa\n5\tbbb\n5\tabc123\n' expect_exit 1 '2 distinct failed revisions'
STUB_CHECKS=$failed_check HISTORY_ERROR=1 expect_exit 3 'history'
STUB_CHECKS=$failed_check HISTORY='2\n5\tabc123\n' expect_exit 3 'history'
STUB_CHECKS=$failed_check HISTORY='1\n5\taaa\n' expect_exit 3 'history'
STUB_CHECKS=$failed_check HISTORY='2\n?\taaa\n5\tabc123\n' expect_exit 3 'history'
# A timed-out PR revision and two ordinary failures exhaust the budget too.
for result in timed_out action_required cancelled startup_failure; do
  STUB_CHECKS=$failed_check HISTORY="3\n5\tddd\t14\t1\t$result\n5\teee\n5\tabc123\n" \
    expect_exit 3 '3 distinct failed revisions.*stop'
done
# Push runs may lack a PR association or check row. Ignore unrelated SHAs, count each PR SHA once.
for result in failure timed_out action_required cancelled startup_failure; do
  STUB_CHECKS=$failed_check HISTORY='2\n5\teee\n5\tabc123\n' COMMITS='ddd\neee\nabc123' \
    PUSHES="3\n0\tddd\t17\t1\t$result\n5\teee\t18\t1\tfailure\n0\tfff\t19\t1\tfailure\n" \
    expect_exit 3 '3 distinct failed revisions.*stop'
done
# Both earlier failures passed on rerun. Their first attempts still consume the budget.
STUB_CHECKS=$failed_check RERUNS=1 expect_exit 3 '3 distinct failed revisions.*stop'
# A push check and an external commit status failed on two otherwise successful heads.
STUB_CHECKS=$failed_check MIXED=1 expect_exit 3 '3 distinct failed revisions.*stop'
# Two earlier revisions have only push or external results, without a pull_request workflow row.
STUB_CHECKS=$failed_check HISTORY='1\n5\tabc123\n' COMMITS='aaa\nbbb\nabc123' expect_exit 3 '3 distinct failed revisions.*stop'
# A manual workflow on the same revision cannot consume a fix.
STUB_CHECKS=$failed_check HISTORY='3\n5\tccc\t8\t1\tsuccess\n5\tccc\t9\t1\tsuccess\n5\tabc123\n' COMMITS='ccc\nabc123' expect_exit 1 '1 distinct failed'
[ "$(grep -c 'commits/ccc/check-runs' "$TRACE")" = 1 ] || fail "duplicate history lookup"
startup='8\t2026-12-15T10:00:01Z\tstartup_failure\tHarness\turl\n'
STUB_CHECKS='' STUB_RUNS=$startup expect_exit 3 'failed to start'
STUB_CHECKS='pending\tCheck\turl\tCheck\n' STUB_RUNS=$startup expect_exit 3 'failed to start'
STUB_CHECKS='cancel\tCheck\turl\tCheck\n' expect_exit 3 'cancelled'
STUB_CHECKS='pending\tCheck\turl\tCheck\n' expect_exit 3 'pending'
STUB_ERROR='offline' expect_exit 3 'could not read'

# No pull request number: usage, not a pass.
out=$(PATH="$stub:$PATH" bash "$wait_for_checks" 2>&1) && fail "no pull request number, yet it exited 0"

if [ "$failures" -ne 0 ]; then
  echo "wait-for-checks.test.sh: $failures failed." >&2
  exit 1
fi
echo "wait-for-checks.test.sh: all passed."
