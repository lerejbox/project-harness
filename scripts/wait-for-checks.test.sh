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

# gh pr checks: --json prints STUB_CHECKS (bucket, name, link per line, tab-separated, as the
# script's --jq asks); --watch exits with STUB_WATCH_EXIT.
# gh run list: prints STUB_FAILED_SHAS, the head commit of each failed Check run of the branch's pull request, one per line.
cat > "$stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr checks 5 --watch"*) exit "${STUB_WATCH_EXIT:-0}" ;;
  "pr checks 5 --json"*)
    [ -z "${STUB_ERROR:-}" ] || { echo "$STUB_ERROR" >&2; exit 1; }
    printf '%b' "${STUB_CHECKS:-}" ;;
  "pr view 5 --json headRefName"*) echo 5-some-branch ;;
  "run list --branch 5-some-branch --workflow check.yml --event pull_request"*) printf '%b' "${STUB_FAILED_SHAS:-}" ;;
  *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$stub/sleep"
chmod +x "$stub/gh" "$stub/sleep"

run() { PATH="$stub:$PATH" bash "$wait_for_checks" 5 2>&1; }

# Every check passed.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\npass\tHarness\thttps://example.com/2\n' run) \
  || fail "all checks passed, yet it exited non-zero: $out"
echo "$out" | tail -1 | grep -q "2 checks passed" || fail "all passed: the last line is not the verdict: $(echo "$out" | tail -1)"

# One check failed: a non-zero exit, the check's name and link, and the verdict on the last line,
# so a reader of trimmed output (| tail -1) still sees the failure.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='pass\tCheck\thttps://example.com/1\nfail\tHarness\thttps://example.com/2\n' run) \
  && fail "a check failed, yet it exited 0: $out"
echo "$out" | grep -q "Harness.*https://example.com/2" || fail "it did not name the failed check and its link: $out"
echo "$out" | tail -1 | grep -q "1 of 2 checks failed: Harness" || fail "one failed: the last line is not the verdict: $(echo "$out" | tail -1)"

# A cancelled check counts as failed.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='cancel\tCheck\thttps://example.com/1\n' run) && fail "a cancelled check exited 0: $out"

# No checks ever reported: a failure, not a pass.
out=$(STUB_CHECKS='' run) && fail "no checks reported, yet it exited 0: $out"
echo "$out" | tail -1 | grep -qi "no checks" || fail "no checks: the last line does not say so: $out"

# A check still pending after --watch returns (it stopped early, or a check registered late)
# is not a pass.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\npending\tHarness\thttps://example.com/2\n' run) \
  && fail "a check still pending, yet it exited 0: $out"
echo "$out" | tail -1 | grep -q "pending: Harness" || fail "pending: the last line does not name the pending check: $(echo "$out" | tail -1)"

# gh's own error (a wrong number, signed out) is shown, not turned into a wait and a guess.
out=$(STUB_ERROR="HTTP 401: Bad credentials" run) && fail "gh failed, yet it exited 0: $out"
echo "$out" | grep -q "Bad credentials" || fail "it hid gh's error: $out"

# A skipped check is not counted as passed.
out=$(STUB_CHECKS='pass\tCheck\thttps://example.com/1\nskipping\tDeploy\thttps://example.com/3\n' run) \
  || fail "a skipped check made it exit non-zero: $out"
echo "$out" | tail -1 | grep -q "1 check passed, 1 skipped" || fail "skipped: the verdict counts it wrongly: $(echo "$out" | tail -1)"

# A failed GitHub Actions check comes with the command that shows its log.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='fail\tCheck\thttps://github.com/o/r/actions/runs/123/job/456\n' run)
echo "$out" | grep -qF "gh run view 123 --log-failed" || fail "it did not give the failed check's log command: $out"

# The fix loop stops at 3 failed fix attempts: commits on the branch whose Check run failed, each counted once.
failed_check='fail\tCheck\thttps://github.com/o/r/actions/runs/123/job/456\n'
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS=$failed_check STUB_FAILED_SHAS='aaa\nbbb\n' run)
status=$?
[ "$status" -eq 1 ] || fail "2 failed commits: expected exit 1, got $status: $out"
echo "$out" | grep -q "Check has failed on 2 of this pull request's commits" || fail "2 failed commits: the count is not given: $out"
# A re-run of a flaky check on the same commit is not another attempt.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS=$failed_check STUB_FAILED_SHAS='aaa\naaa\nbbb\n' run)
status=$?
[ "$status" -eq 1 ] || fail "a re-run counted as an attempt: expected exit 1, got $status: $out"
echo "$out" | grep -q "on 2 of this pull request's commits" || fail "a re-run counted as an attempt: $out"
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS=$failed_check STUB_FAILED_SHAS='aaa\nbbb\nccc\n' run)
status=$?
[ "$status" -eq 3 ] || fail "3 failed commits: expected exit 3, got $status: $out"
echo "$out" | tail -1 | grep -q "on 3 of this pull request's commits: stop fixing, comment on the pull request and report" || fail "3 failed commits: the last line does not say to stop: $(echo "$out" | tail -1)"
# Check failed on 3 earlier commits and passes now, while another check fails: that failure is still fixable.
out=$(STUB_WATCH_EXIT=1 STUB_CHECKS='pass\tCheck\thttps://example.com/1\nfail\tHarness\thttps://example.com/2\n' STUB_FAILED_SHAS='aaa\nbbb\nccc\n' run)
status=$?
[ "$status" -eq 1 ] || fail "Check passes now but failed on 3 earlier commits: expected exit 1, got $status: $out"

# No pull request number: usage, not a pass.
out=$(PATH="$stub:$PATH" bash "$wait_for_checks" 2>&1) && fail "no pull request number, yet it exited 0"

if [ "$failures" -ne 0 ]; then
  echo "wait-for-checks.test.sh: $failures failed." >&2
  exit 1
fi
echo "wait-for-checks.test.sh: all passed."
