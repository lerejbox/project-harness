#!/usr/bin/env bash
# Prints the harness files among a set of changed paths, as listed in harness-paths beside this script.
# Usage: harness-files.sh [--other] [<pull request number>]
#   --other    print the paths that are not harness files instead.
#   <number>   read that pull request's changed paths from GitHub (needs GH_TOKEN and REPO);
#              without it, read paths on stdin, one per line. A renamed file counts under both names.
set -o pipefail
list="$(dirname "$0")/harness-paths"
want=1
[ "${1:-}" = "--other" ] && { want=0; shift; }
if [ $# -gt 0 ]; then
  # GitHub lists at most 3000 of a pull request's files, so a larger one cannot be judged.
  total=$(gh api "repos/$REPO/pulls/$1" --jq .changed_files) || exit 1
  [ "$total" -lt 3000 ] || { echo "harness-files: pull request $1 changes $total files; GitHub lists only 3000, so split it." >&2; exit 1; }
  gh api "repos/$REPO/pulls/$1/files" --paginate --jq '.[] | .filename, (.previous_filename // empty)' || exit 1
else
  cat
fi | awk -v want="$want" '
  NR == FNR { if ($0 !~ /^(#|[[:space:]]*$)/) listed[$0]; next }
  {
    harness = 0
    for (entry in listed)
      if ($0 == entry || (entry ~ /\/$/ && index($0, entry) == 1)) harness = 1
    if (harness == want) print
  }
' "$list" -
