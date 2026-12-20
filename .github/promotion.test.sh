#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
rule=$(sed -n '/^          set -u/,$p' .github/workflows/harness.yml)
export PR=1 REPO=example/app BASE=main SOURCE=dev SOURCE_REPO=example/app
gh() {
  case "$*" in
    *changed_files*) echo 2 ;;
    *patch*) ;;
    *files*) printf '%s\n' AGENTS.md app.js ;;
    *labels*) ;;
    *) return 1 ;;
  esac
}
export -f gh
bash -eu -c "$rule" | grep -F 'Promotion from dev'
for source in 'example/app topic main' 'fork/app dev main' 'example/app topic dev'; do
  read -r SOURCE_REPO SOURCE BASE <<< "$source"
  if output=$(bash -eu -c "$rule" 2>&1); then exit 1; fi
  grep -F 'together with these other files' <<< "$output"
done
