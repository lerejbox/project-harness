#!/usr/bin/env bash
# Independent reviews reserve one round before any provider starts.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../scripts/bug-review"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. "$here/offline.sh" "$work" || exit 1
git init -q -b main "$work/repo"
cd "$work/repo"

commit() {
  git -c user.name=t -c user.email=t@example.com commit -qm "$1 (#84)"
}

echo base > app
git add app
commit base
base=$(git rev-parse HEAD)
git remote add origin "$work/repo"
git fetch -q origin main
git switch -qc feature
echo change > app
git add app
commit change
head=$(git rev-parse HEAD)

# Same repository, same issue, one reservation even across linked worktrees.
begin() {
  bash "$script" --begin-round "$head" "$base" origin/main 84 codex Comprehensive author
}

pass=$(begin)
[[ "$pass" =~ ^[0-9a-f]{32}$ ]] || { echo "expected one review ID, got $pass"; exit 1; }
reject() {
  local status=0 out
  out=$("$@" 2>&1) || status=$?
  [ "$status" -eq 3 ] || { echo "expected review stop, got $status: $out"; exit 1; }
}
reject begin
git worktree add -q -b another "$work/linked" HEAD
(
  cd "$work/linked"
  reject begin
  git switch -qc standalone
  echo next >> app
  git add app
  commit standalone
  head=$(git rev-parse HEAD)
  reject begin
  reject bash "$script" --begin-round "$head" "$base" origin/main 84 claude Comprehensive author
  git switch -qc independent
  bash "$script" --begin-round "$head" "$base" origin/main 85 claude Comprehensive author >/dev/null
  git switch -qc unrelated
  echo another >> app
  git add app
  commit another
  echo local >> app
  bash "$script" --begin-round "$(git rev-parse HEAD)" "$base" origin/main - codex Comprehensive author standalone >/dev/null
  grep -qx local app
)
echo later >> app
git add app
commit later
head=$(git rev-parse HEAD)
reject begin
reject bash "$script" --begin-round "$head" --extra-rounds 1
echo "review reservation: passed."

# The template suite runs the full transition matrix. Its nested setup tests
# exercise reservation above and verify that the installed inputs are identical.
if [[ ${HARNESS_SETUP_TESTING:-} == 1 && -n ${HARNESS_TEMPLATE_DIR:-} && -f "$here/harness-version" ]]; then
  for file in .github/{offline.sh,review-rounds.test.sh,review-pass,review-pass.test,review-json,review-declaration,review-declaration.json} \
    scripts/{bug-review,wait-for-checks} docs/agents/review-pass.md \
    .{agents,claude}/skills/{implement/{SKILL,PR},standards-review/SKILL}.md; do
    cmp "$HARNESS_TEMPLATE_DIR/$file" "$here/../$file"
  done
  echo "setup: installed review commands, tests and instructions match the template."
  exit 0
fi
cd "$work"
mkdir bin
cat > bin/gh <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr view 7 --json headRefOid --jq .headRefOid")
    if [[ -n ${STUB_WATCH_ONCE:-} && ! -f .git/missed ]]; then touch .git/missed; exit 1; fi
    if [ -n "${STUB_WATCH_DNS:-}" ]; then echo "Could not resolve host: github.com" >&2; exit 1; fi
    echo "$STUB_HEAD" ;;
  "pr view 7 --json "*)
    [ -z "${STUB_DELAY:-}" ] || sleep "$STUB_DELAY"
    if [[ ! -f .git/watched ]]; then echo "$STUB_PR"; exit 0; fi
    echo read >> .git/final-reads
    case "${STUB_FINAL:-}" in
      silent) exit 1 ;;
      once) if [[ ! -f .git/failed ]]; then touch .git/failed; exit 1; fi ;;
      timeout) if [[ ! -f .git/failed ]]; then touch .git/failed; exec sleep 20; fi ;;
    esac
    echo "$STUB_AFTER" ;;
  "pr checks 7 --json "*)
    if [[ -n ${STUB_FAILURE_THEN_ERROR:-} ]]; then
      echo read >> .git/check-reads
      case $(wc -l < .git/check-reads) in
        1) printf 'fail\tCheck\turl\tCheck\n'; exit 0 ;;
        2) exit 1 ;;
      esac
    fi
    if [[ -n ${STUB_AFTER:-} ]]; then touch .git/watched; fi; printf '%s\tCheck\thttps://example.com/check\tCheck\npass\tHarness\thttps://example.com/harness\tHarness\n' "$STUB_BUCKET" ;;
  "api repos/{owner}/{repo}/actions/runs?head_sha=${STUB_HEAD:-absent}"*)
    if [[ -n ${STUB_PARTIAL:-} && ! -f .git/partial ]]; then
      touch .git/partial
      printf '2\t2026-12-01\tstartup_failure\tPartial\turl\n'
      exit 1
    fi
    printf '1\t2026-12-01\tsuccess\tCheck\turl\t.github/workflows/check.yml\tpull_request\n' ;;
  "api repos/{owner}/{repo}/pulls/7/commits?"*) echo "$STUB_HISTORY" ;;
  "api repos/{owner}/{repo}/issues/7/timeline?"*) echo '[[]]' ;;
  "api repos/{owner}/{repo}/commits/"*"/statuses?"*) echo '[[]]' ;;
  "api repos/{owner}/{repo}/commits/"*) echo '[{"check_runs":[{"conclusion":"failure"}],"total_count":1}]' ;;
  "api repos/{owner}/{repo}/actions/runs?head_sha="*) echo '[{"workflow_runs":[],"total_count":0}]' ;;
  "api graphql "*)
    if [[ -n "${STUB_ADVANCE:-}" ]]; then git update-ref refs/heads/dev "$STUB_ADVANCE" || exit 1; fi
    echo "$STUB_EDIT" ;;
  "api repos/{owner}/{repo}/actions/runs/100") if [ -n "${STUB_DNS:-}" ]; then echo "Could not resolve host: api.github.com" >&2; exit 1; fi; echo "$STUB_CHECK" ;;
  "api repos/{owner}/{repo}/actions/runs/101") echo "$STUB_INITIAL" ;;
  "api repos/{owner}/{repo}/actions/runs/102") echo "$STUB_RUN" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x bin/gh
export PATH="$work/bin:$PATH"
offline_tools "$work/bin" gh
if [[ ! -f "$here/harness-version" ]]; then
  mkdir installed
  git -C "$here/.." ls-files -s > installed/entries
  (
    cd installed
    node -e '
      const source = process.argv[1]
      const fs = require("node:fs")
      const path = require("node:path")
      for (const line of fs.readFileSync("entries","utf8").trimEnd().split("\n")) {
        const file = line.split("\t")[1]
        fs.mkdirSync(path.dirname(file),{recursive:true})
        fs.copyFileSync(path.join(source,"..",file),file)
      }
      const settings = require(source + "/harness-settings.cjs").defaults()
      require(source + "/distribution.cjs").build("entries", JSON.stringify(settings), "v1.0.0", "fixture", "local")
    ' "$here"
  )
  cp "$here/review-pass.test" installed/.harness/lib/
  REVIEW_BASH="$BASH" node --test --test-name-pattern='Missing PR body|Damaged evidence|Final GitHub read|failed watcher' \
    --test-reporter=tap installed/.harness/lib/review-pass.test > installed/results ||
    { cat installed/results; exit 1; }
  cat installed/results
  grep -qx '# pass 15' installed/results || { echo "Expected all 15 installed verification cases."; exit 1; }
fi
REVIEW_BASH="$BASH" node --test "$here/review-pass.test"
