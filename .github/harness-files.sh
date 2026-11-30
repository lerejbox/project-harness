#!/usr/bin/env bash
# Prints the harness files among a set of changed paths, as listed in harness-paths beside this script.
# With a pull request number, reads that pull request's changed paths from GitHub (needs GH_TOKEN and REPO);
# with no argument, reads paths on stdin, one per line. A renamed file counts under both names.
list="$(dirname "$0")/harness-paths"
if [ $# -gt 0 ]; then
  gh api "repos/$REPO/pulls/$1/files" --paginate --jq '.[] | .filename, (.previous_filename // empty)' || exit 1
else
  cat
fi | awk '
  NR == FNR { if ($0 !~ /^(#|[[:space:]]*$)/) listed[$0]; next }
  {
    for (entry in listed)
      if ($0 == entry || (entry ~ /\/$/ && index($0, entry) == 1)) { print; next }
  }
' "$list" -
