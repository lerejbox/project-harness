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

revision() {
  git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m change
  head=$(git rev-parse HEAD)
}

begin() {
  local expected=$1 status=0 out
  shift
  out=$(bash "$script" --begin-round "$head" "$@" 2>&1) || status=$?
  if [ "$status" -ne "$expected" ] || [[ $out != *"$message"* ]]; then
    echo "FAIL: expected exit $expected and '$message', got $status and '$out'" >&2
    exit 1
  fi
}

for n in 1 2 3 4; do
  revision
  message="round $n of 4"
  begin 0
  # Standalone reviews cover committed work even when unrelated edits remain.
  printf '%s\n' "$n" > pending.txt
  begin 0
done
revision
message="review limit reached"
begin 3

# Replaying approval for one extra round must not grant a second one.
message="round 5 of 5"
begin 0 --extra-rounds 1
begin 0
revision
message="review limit reached"
begin 3 --extra-rounds 1
begin 3
echo "review rounds: passed."
