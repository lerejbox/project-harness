# Both scanners compare against the pull request base or the remote default.
base="origin/${BASE_REF:-HEAD}"
if ! git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  echo "Cannot resolve $base. Locally, fetch the base branch and set origin/HEAD with git remote set-head origin --auto. In CI, check BASE_REF and fetch-depth: 0." >&2
  return 1
fi
