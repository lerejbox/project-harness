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
    "api repos/$REPO/issues/$PR --jq "*)
      [ "${lookup:-}" != error ] || return 1
      echo "$lookup" ;;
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
  if output=$(bash -eu -c "$rule" 2>&1); then result=pass; else result=fail; fi
  if [ "$result" != "$2" ] || ! grep -Fxq "api $3" "$log" || [[ $output != *"${4:-}"* ]]; then
    echo "Unexpected $result for $REPO with $files: $output"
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
remove="-X DELETE repos/$REPO/issues/7/labels/harness"
check $'docs/usage.md\napp.js' pass "$remove"
export deny=yes lookup=false
diagnostic="could not confirm removal of the harness label"
check app.js fail "$remove" "$diagnostic"
export lookup=error
check app.js fail "$remove" "$diagnostic"
export lookup=true
check app.js pass "$remove"
echo 'Harness labels passed'
