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

outer=$(git -C "$work/repo" rev-parse --show-toplevel)
GIT_DIR="$outer/.git" GIT_WORK_TREE="$outer" node --test --test-name-pattern='linked sessions' .github/issue-drafts.test.cjs || exit 1
if git -C "$work/repo" rev-parse --verify HEAD 2>/dev/null; then
  echo 'Draft tests committed into the calling repository' >&2
  exit 1
fi
