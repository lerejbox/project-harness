#!/usr/bin/env bash
# Exercise the trusted workflow with a fake GitHub client, including label write failures.
set -eu
cd "$(dirname "$0")/.."
rule=$(sed -n '/^          set -u/,$p' .github/workflows/harness.yml)
test -n "$rule"
log=$(mktemp)
trap 'rm -f "$log"' EXIT
export log PR=7 BASE=dev SOURCE=topic REPO=lerejbox/project-harness SOURCE_REPO=lerejbox/project-harness
gh() {
  case "$*" in
    *changed_files*) echo 2 ;;
    *patch*) ;;
    *files*) printf '%s\n' "$files" ;;
    *labels*) echo "$*" >> "$log"; test "${deny:-no}" = no ;;
    *) return 1 ;;
  esac
}
export -f gh
check() {
  export files=$1
  : > "$log"
  if bash -eu -c "$rule" > /dev/null 2>&1; then result=pass; else result=fail; fi
  if [ "$result" != "$2" ] || ! grep -Fxq "api $3" "$log"; then
    echo "Unexpected $result for $REPO with $files"
    cat "$log"
    exit 1
  fi
}
label="repos/$REPO/issues/7/labels -f labels[]=harness"
check README.md pass "$label"
check AGENTS.md pass "$label"
check $'README.md\nAGENTS.md' pass "$label"
export deny=yes
check README.md fail "$label"
export deny=no REPO=example/app SOURCE_REPO=example/app
label="repos/$REPO/issues/7/labels -f labels[]=harness"
check docs/memory/checkout.md pass "$label"
check CODING_STANDARDS.md pass "$label"
check .agents/skills/implement/SKILL.md pass "$label"
check $'AGENTS.md\napp.js' fail "$label"
check $'docs/usage.md\napp.js' pass "-X DELETE repos/$REPO/issues/7/labels/harness"
echo 'Harness labels passed'
