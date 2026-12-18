#!/usr/bin/env bash
# Tests for scripts/scan-secrets: which commits it scans, and what it reports.
# scripts/check runs this file. Each case runs it in a fresh clone of a throwaway origin.
set -u
# setup.test.sh runs scripts/check in projects it sets up, with gitleaks stubbed: these cases need the real one.
[ -n "${HARNESS_SETUP_TESTING:-}" ] && exit 0
command -v gitleaks >/dev/null 2>&1 || { echo "note: gitleaks is not installed here, so scan-secrets was not tested. CI tests it." >&2; exit 0; }
scan="$(cd "$(dirname "$0")" && pwd)/scan-secrets"
. "$(dirname "$0")/scan-fixture.sh" || exit 1

# A GitHub token in the format gitleaks knows, built here so the commit hook passes this file.
token="gh""p_aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3zA5"

# The origin's default branch, main, already holds a secret: only the branch's own commits count.
git init -q -b main "$tmp/seed"
echo "token = $token" > "$tmp/seed/old.txt"
git -C "$tmp/seed" add -A && git -C "$tmp/seed" commit -qm seed
git clone -q --bare "$tmp/seed" "$tmp/origin.git"

# A branch commit that adds a secret fails, naming the file, with the secret redacted.
new_branch
commit config.txt "token = $token"
out=$(run) && fail "a commit added a secret, yet it exited 0: $out"
echo "$out" | grep -q "possible secret" || fail "a finding was reported as a scanner error: $out"
echo "$out" | grep -q "config.txt" || fail "it did not name the file holding the secret: $out"
echo "$out" | grep -qF "$token" && fail "it printed the secret unredacted: $out"

# A scanner failure gives no evidence that a secret needs revoking.
mkdir "$tmp/stub" || exit 1
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/stub/gitleaks" || exit 1
chmod +x "$tmp/stub/gitleaks" || exit 1
(cd "$tmp/work" && PATH="$tmp/stub:$PATH" offline_tools "$tmp/stub" gitleaks) || exit 1
out=$(PATH="$tmp/stub:$PATH" run) && fail "a failed scanner passed"
echo "$out" | grep -q "could not finish" || fail "scanner failure was not reported: $out"
echo "$out" | grep -qi "revoke" && fail "scanner failure prompted credential revocation"

# A secret added, then removed by a later commit, still fails: it stays in the history.
new_branch
commit config.txt "token = $token"
commit config.txt "token = read from the environment"
out=$(run) && fail "a secret added then removed, yet it exited 0: $out"

# A merge can add a secret that neither parent contains.
new_branch
commit feature.txt "feature"
git -C "$tmp/work" switch -qc side HEAD~1
commit side.txt "side"
git -C "$tmp/work" switch -q feature
git -C "$tmp/work" merge -q --no-commit side || exit 1
commit resolution.txt "token = $token"
out=$(run) && fail "a merge added a secret, yet it exited 0: $out"
echo "$out" | grep -q "resolution.txt" || fail "the scan missed the merge resolution: $out"

# A clean branch passes, though the default branch holds a secret.
new_branch
commit notes.txt "nothing secret here"
out=$(run) || fail "a clean branch failed: $out"

# BASE_REF names the default branch where origin/HEAD is not set, as in CI's checkout.
new_branch
commit notes.txt "nothing secret here"
git -C "$tmp/work" remote set-head origin -d
out=$(BASE_REF=main run) || fail "a clean branch with BASE_REF=main failed: $out"
# With neither, it fails and says how to set the base.
out=$(run) && fail "no base to compare with, yet it exited 0: $out"
echo "$out" | grep -q "git remote set-head origin --auto" || fail "no base: it did not say how to set one: $out"

[ "$failures" -eq 0 ] && echo "scan-secrets tests: passed."
exit "$failures"
