#!/usr/bin/env bash
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. .github/offline.sh "$work"
tool="$PWD/.github/issue-drafts.cjs"
git init -q "$work/repo"
if (cd "$work/repo" && printf 'Title\n\nKeep this' | node "$tool" save index new); then
  echo 'Reserved index accepted as a draft' >&2
  exit 1
fi
