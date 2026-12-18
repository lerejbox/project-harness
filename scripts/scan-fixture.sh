# Both scanner tests run in temporary repos, even when called from a git hook.
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
. "$(dirname "$0")/../.github/offline.sh" "$tmp" || exit 1
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
git config --file "$GIT_CONFIG_GLOBAL" core.autocrlf false || exit 1
# CI sets BASE_REF for scripts/check; each case below sets its own.
unset BASE_REF

# new_branch: a fresh clone of origin, on a new branch "feature".
new_branch() { rm -rf "$tmp/work"; git clone -q "$tmp/origin.git" "$tmp/work" && git -C "$tmp/work" switch -qc feature; }
# commit <file> <content>: one commit on the branch.
commit() { printf '%s\n' "$2" > "$tmp/work/$1"; git -C "$tmp/work" add -A && git -C "$tmp/work" commit -qm "$1"; }
run() { (cd "$tmp/work" && bash "$scan") 2>&1; }
