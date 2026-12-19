#!/usr/bin/env bash
# Independent reviews reserve one round before any provider starts.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../scripts/bug-review"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. "$here/offline.sh" "$work" || exit 1
git init -q -b main "$work/repo"
cd "$work/repo"

commit() {
  git -c user.name=t -c user.email=t@example.com commit -qm "$1 (#84)"
}

echo base > app
git add app
commit base
base=$(git rev-parse HEAD)
git remote add origin "$work/repo"
git fetch -q origin main
git switch -qc feature
echo change > app
git add app
commit change
head=$(git rev-parse HEAD)

# Same repository, same issue, one reservation even across linked worktrees.
begin() {
  bash "$script" --begin-round "$head" "$base" origin/main 84 codex Comprehensive author
}

pass=$(begin)
[[ "$pass" =~ ^[0-9a-f]{32}$ ]] || { echo "expected one review ID, got $pass"; exit 1; }
reject() {
  local status=0 out
  out=$("$@" 2>&1) || status=$?
  [ "$status" -eq 3 ] || { echo "expected review stop, got $status: $out"; exit 1; }
}
reject begin
git worktree add -q -b another "$work/linked" HEAD
(cd "$work/linked" && reject begin)
echo later >> app
git add app
commit later
head=$(git rev-parse HEAD)
reject begin
reject bash "$script" --begin-round "$head" --extra-rounds 1
echo "review reservation: passed."
cd "$work"
mkdir bin
cat > bin/gh <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr view 7 --json headRefOid --jq .headRefOid") echo "$STUB_HEAD" ;;
  "pr view 7 --json "*) [ -z "${STUB_DELAY:-}" ] || sleep "$STUB_DELAY"; echo "$STUB_PR" ;;
  "pr checks 7 --json "*) printf '%s\tCheck\thttps://example.com/check\tCheck\npass\tHarness\thttps://example.com/harness\tHarness\n' "$STUB_BUCKET" ;;
  "api repos/{owner}/{repo}/actions/runs?head_sha=$STUB_HEAD"*) printf '1\t2026-12-01\tsuccess\tCheck\turl\t.github/workflows/check.yml\tpull_request\n' ;;
  "api graphql "*) echo "$STUB_EDIT" ;;
  "api repos/{owner}/{repo}/actions/runs/102") echo "$STUB_RUN" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x bin/gh
export PATH="$work/bin:$PATH"
offline_tools "$work/bin" gh
REVIEW_BASH="$BASH" node --test "$here/review-pass.test"
