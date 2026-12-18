#!/usr/bin/env bash
# Exercise suite startup with a harmless fallback and stop at the process boundary.
set -eu
[ -z "${HARNESS_SETUP_TESTING:-}" ] || exit 0
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
root=$(cd "$root" && pwd)
export TMPDIR="$root" GH_CONFIG_DIR="$root/inherited" GH_TOKEN=example GITHUB_TOKEN=example
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=example
# An inherited startup file would put the fallback ahead of the verified stub.
printf 'export PATH="$TMPDIR/bin:$PATH"\n' > "$root/profile"
export BASH_ENV="$root/profile"
. .github/offline.sh "$root"
[[ "$GH_TOKEN" == dummy && -z "${GITHUB_TOKEN:-}" && "$GH_CONFIG_DIR" != "$root/inherited" ]]
entries=$(ls -A "$GH_CONFIG_DIR")
[[ -d "$GH_CONFIG_DIR" && -z "$entries" ]]
[[ "$GIT_ALLOW_PROTOCOL" == file && "$GIT_TERMINAL_PROMPT" == 0 ]]
helper=$(git config --get credential.helper)
[[ -z "$helper" ]]
repo="$root/source"
git init -q "$repo"
mkdir "$root/bin" "$repo/scripts" "$repo/.github"
cp scripts/{setup,wait-for-checks}.test.sh "$repo/scripts/"
cp .github/offline.sh "$repo/.github/"
export called="$root/called"
# Observe an attempted launch even when the command would fail before calling gh.
bash() {
  case "${1:-}" in
    */scripts/setup|*/scripts/wait-for-checks) echo "started $1" >> "$called"; return 1 ;;
    *) command bash "$@" ;;
  esac
}
export -f bash
printf '#!/usr/bin/env bash\necho fallback >> "$called"\nexit 1\n' > "$root/bin/gh"
# Remove a selected stub after the suite makes it executable.
export missing=gh
cat > "$root/bin/chmod" <<'STUB'
#!/usr/bin/env bash
command -p chmod "$@" || exit 1
for file; do
  case "$file" in */"$missing") rm -f "$file" || exit 1 ;; esac
done
STUB
chmod +x "$root/bin/"*
export PATH="$root/bin:$PATH"
[ "$(command -v gh)" = "$root/bin/gh" ]

failed=0
reject() {
  local out
  if out=$(bash "$repo/scripts/$1.test.sh" 2>&1) || [ -e "$called" ] || [[ "$out" != *"$3"* ]]; then
    echo "FAIL: $1 did not stop at startup for $2: ${out:0:200}" >&2
    if [ -e "$called" ]; then head -2 "$called" >&2; rm "$called"; fi
    failed=1
  fi
}

for suite in setup wait-for-checks; do reject "$suite" "missing gh" "offline: expected gh"; done
missing=semgrep reject setup "missing scanner" "offline: expected semgrep"
rm "$root/bin/chmod"
mkdir "$root/selected"
printf '#!/usr/bin/env bash\necho selected\n' > "$root/selected/gh"
chmod +x "$root/selected/gh"
(
  export PATH="$root/selected:$PATH"
  offline_tools "$root/selected" gh
  selected=$(bash -c 'gh --version')
  [[ "$selected" == selected && ! -e "$called" ]]
)
gh() { echo shadow >> "$called"; exit 1; }
export -f gh
reject wait-for-checks "shadowed gh" "offline: expected gh"
unset -f gh
TMPDIR="$repo" reject setup "enclosing worktree" "offline: choose a TMPDIR outside"
# Git Bash mktemp preserves the drive letter. Elsewhere reproduce the same PATH split.
if command -v cygpath >/dev/null; then
  TMPDIR=$(cygpath -m "$root")
else
  mkdir "$root/C:"
  TMPDIR="$root/C:"
fi
for suite in setup wait-for-checks; do reject "$suite" "drive letter" "offline: use a POSIX TMPDIR"; done
[ "$failed" -eq 0 ] || exit 1
echo "offline tests: passed."
