#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
[ ! -f .github/harness-version ] || exit 0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  sed -n '/^formatter_hook() {/,/^}/p' scripts/setup
  sed -n '/^  formatter_hook typescript /s/ |$//p' scripts/setup
} | bash > "$work/hook"
git init -q "$work/project"
cd "$work/project"
npx() { echo formatted >> app.$ext; }
for ext in mts cts; do
  echo staged > "app.$ext"
  git add "app.$ext"
  echo extra >> "app.$ext"
  if (fail=0; source ../hook; exit "$fail"); then
    echo "Expected the formatter to stop before staging extra edits to app.$ext" >&2
    exit 1
  fi
  test "$(git show ":app.$ext")" = staged
  test "$(cat "app.$ext")" = $'staged\nextra'
  git add "app.$ext"
  (fail=0; source ../hook; exit "$fail")
  test "$(git show ":app.$ext" | tail -1)" = formatted
  git diff --quiet
  git rm --cached -q "app.$ext"
done
