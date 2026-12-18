#!/usr/bin/env bash
# Prints the harness files among a set of changed paths, as listed in harness-paths beside this script.
# Usage: harness-files.sh [--other] [<pull request number>]
#   --other    print the paths that are not harness files instead.
#   <number>   read that pull request's changed paths from GitHub (needs GH_TOKEN and REPO);
#              without it, read paths on stdin, one per line. A renamed file counts under both names.
#              Lines the pull request adds to harness-paths count too: a new harness file is listed
#              in the same pull request that adds it. This only ever makes more files harness.
set -o pipefail
list="$(dirname "$0")/harness-paths"
want=1
[ "${1:-}" = "--other" ] && { want=0; shift; }
added=""
if [ $# -gt 0 ]; then
  # GitHub lists at most 3000 of a pull request's files, so a larger one cannot be judged.
  total=$(gh api "repos/$REPO/pulls/$1" --jq .changed_files) || exit 1
  [ "$total" -le 3000 ] || { echo "harness-files: pull request $1 changes $total files; GitHub lists only 3000, so split it." >&2; exit 1; }
  # Read from the API's patch, never the pull request's checkout: the code being judged is not run.
  patch=$(gh api "repos/$REPO/pulls/$1/files" --paginate \
    --jq '.[] | select(.filename == ".github/harness-paths") | .patch // "none"') || exit 1
  [ "$patch" != none ] || echo "harness-files: GitHub sent no patch for .github/harness-paths, so paths this pull request adds to it are not counted." >&2
  added=$(printf '%s\n' "$patch" | sed -n 's/^+//p')
fi
# Each part of a pipeline runs in a subshell, so added is set above, before the pipeline starts.
if [ $# -gt 0 ]; then
  gh api "repos/$REPO/pulls/$1/files" --paginate --jq '.[] | .filename, (.previous_filename // empty)' || exit 1
else
  cat
fi | ADDED=$added awk -v want="$want" '
  function matches(file, entry, star, name, suffix) {
    if (entry ~ /\/$/) return index(file, entry) == 1
    star = index(entry, "/*.")
    if (!star) return file == entry
    if (substr(file, 1, star) != substr(entry, 1, star)) return 0
    name = substr(file, star + 1)
    suffix = substr(entry, star + 2)
    return !index(name, "/") && length(name) > length(suffix) &&
      substr(name, length(name) - length(suffix) + 1) == suffix
  }
  BEGIN {
    n = split(ENVIRON["ADDED"], extra, "\n")
    for (i = 1; i <= n; i++) if (extra[i] !~ /^(#|[[:space:]]*$)/) listed[extra[i]]
  }
  NR == FNR { if ($0 !~ /^(#|[[:space:]]*$)/) listed[$0]; next }
  {
    # Compare each entry with the path and with each part of it that starts after a /.
    harness = 0
    for (entry in listed)
      for (rest = $0; rest != ""; rest = (i = index(rest, "/")) ? substr(rest, i + 1) : "")
        if (matches(rest, entry)) harness = 1
    if (harness == want) print
  }
' "$list" -
