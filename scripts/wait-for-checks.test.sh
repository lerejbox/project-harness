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
cat > "$stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr checks 5 --watch"*) exit "${STUB_WATCH_EXIT:-0}" ;;
  "pr checks 5 --json"*) printf '%b' "${STUB_CHECKS:-}" ;;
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

# No pull request number: usage, not a pass.
out=$(PATH="$stub:$PATH" bash "$wait_for_checks" 2>&1) && fail "no pull request number, yet it exited 0"

if [ "$failures" -ne 0 ]; then
  echo "wait-for-checks.test.sh: $failures failed." >&2
  exit 1
fi
echo "wait-for-checks.test.sh: all passed."
