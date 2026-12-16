# Both scanner tests run in temporary repos, even when called from a git hook.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX GIT_ALTERNATE_OBJECT_DIRECTORIES
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.autocrlf GIT_CONFIG_VALUE_0=false
# CI sets BASE_REF for scripts/check; each case below sets its own.
unset BASE_REF

# new_branch: a fresh clone of origin, on a new branch "feature".
new_branch() { rm -rf "$tmp/work"; git clone -q "$tmp/origin.git" "$tmp/work" && git -C "$tmp/work" switch -qc feature; }
# commit <file> <content>: one commit on the branch.
commit() { printf '%s\n' "$2" > "$tmp/work/$1"; git -C "$tmp/work" add -A && git -C "$tmp/work" commit -qm "$1"; }
run() { (cd "$tmp/work" && bash "$scan") 2>&1; }
