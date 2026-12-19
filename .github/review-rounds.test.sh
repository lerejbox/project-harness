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
REVIEW_BASH="$BASH" node --test "$here/review-pass.test"
