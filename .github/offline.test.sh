#!/usr/bin/env bash
# Exercise suite startup in a tiny checkout with no real setup or watcher.
set -eu
[ -z "${HARNESS_SETUP_TESTING:-}" ] || exit 0
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
root=$(cd "$root" && pwd)
[[ "$root" == /* && "$root" != *:* ]]
for name in "${!GIT_@}"; do unset "$name"; done
export TMPDIR="$root" GH_CONFIG_DIR="$root/config" GH_TOKEN=dummy
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
repo="$root/source"
git init -q "$repo"
mkdir "$GH_CONFIG_DIR" "$root/bin" "$repo/scripts" "$repo/.github"
cp scripts/{setup,wait-for-checks}.test.sh "$repo/scripts/"
if [ -f .github/offline.sh ]; then cp .github/offline.sh "$repo/.github/"; fi
export called="$root/called"
for tool in setup wait-for-checks; do
  printf 'echo "started $0" >> "$called"\ngh --version\nexit 1\n' > "$repo/scripts/$tool"
done
printf '#!/usr/bin/env bash\necho fallback >> "$called"\nexit 1\n' > "$root/bin/gh"
# Remove gh after the suite makes its stubs executable.
cat > "$root/bin/chmod" <<'STUB'
#!/usr/bin/env bash
command -p chmod "$@" || exit 1
for file; do
  case "$file" in */gh) rm -f "$file" || exit 1 ;; esac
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
rm "$root/bin/chmod"
# A child Bash can reload a profile that puts a different gh ahead of the stub.
printf 'export PATH="%s/bin:$PATH"\n' "$root" > "$root/profile"
if ! BASH_ENV="$root/profile" bash scripts/wait-for-checks.test.sh > "$root/watcher.log" 2>&1 || [ -e "$called" ]; then
  echo "FAIL: child shell did not keep the watcher's gh stub" >&2
  head -2 "$root/watcher.log" >&2
  if [ -e "$called" ]; then head -2 "$called" >&2; rm "$called"; fi
  failed=1
fi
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
