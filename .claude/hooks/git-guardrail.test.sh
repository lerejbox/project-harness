#!/usr/bin/env bash
# Tests for git-guardrail.sh: each case is a command an agent might run and whether the hook blocks it.
# scripts/check runs this file.
cd "$(dirname "$0")" || exit 1
# A git hook exports GIT_DIR and its kin; inherited, the temporary repository's git commands would change this one.
for name in $(env | sed -n 's/^\(GIT_[A-Za-z_]*\)=.*/\1/p'); do unset "$name"; done
fail=0

# expect <blocked|allowed> <command>
expect() {
  local want=$1 cmd=$2 json got
  json=$(printf '%s' "$cmd" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$json" | bash ./git-guardrail.sh >/dev/null 2>&1
  [ $? -eq 2 ] && got=blocked || got=allowed
  [ "$got" = "$want" ] || { echo "FAIL: expected $want, got $got: $cmd" >&2; fail=1; }
}

expect allowed 'git status'
expect allowed 'git push -u origin 12-some-branch'
expect blocked 'git push --force origin 12-some-branch'
expect blocked 'git reset --hard HEAD~1'
expect blocked 'git commit --no-verify -m wip'
expect allowed 'git commit -m "do not git reset --hard here"'
expect allowed 'git config --get core.hooksPath'
expect blocked 'git config core.hooksPath /dev/null'

# An agent opens pull requests; only the user merges them.
expect allowed 'gh pr create --title x --body y'
expect allowed 'gh pr checks --watch'
expect allowed 'gh pr view 12 --json mergeable'
expect blocked 'gh pr merge 12 --squash'
expect blocked 'gh pr merge --auto'
expect blocked 'cd repo && gh pr merge 12'
expect blocked 'gh api -X PUT repos/o/r/pulls/12/merge'
expect allowed 'gh pr comment 12 --body "ready to gh pr merge"'
expect blocked 'gh -R o/r pr merge 12'
expect blocked 'gh pr -R o/r merge 12'
expect blocked 'gh api -X PUT "repos/o/r/pulls/12/merge"'
expect blocked "gh api --method PUT 'repos/o/r/pulls/12/merge'"
expect blocked 'gh api graphql -f query="mutation { mergePullRequest(input: {}) { clientMutationId } }"'
expect blocked 'gh api repos/o/r/merges -f base=main -f head=12-some-branch'
# Reading whether a pull request is merged changes nothing.
expect allowed 'gh api repos/o/r/pulls/12/merge'
# On Windows, gh can be called by its file name.
expect blocked 'gh.exe pr merge 12'
expect blocked 'gh.exe api -X PUT repos/o/r/pulls/12/merge'

# On the default branch, a push that names no other branch goes to the default branch.
hook="$PWD/git-guardrail.sh"
repo=$(mktemp -d)
git -C "$repo" init -q -b main
# Without an origin, the hook takes init.defaultBranch as the default branch; pin it so a machine set to master agrees.
git -C "$repo" config init.defaultBranch main
on_main() {
  local want=$1 cmd=$2 got
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$cmd" | (cd "$repo" && bash "$hook") >/dev/null 2>&1
  [ $? -eq 2 ] && got=blocked || got=allowed
  [ "$got" = "$want" ] || { echo "FAIL: on main, expected $want, got $got: $cmd" >&2; fail=1; }
}
on_main blocked 'git push'
on_main blocked 'git push origin HEAD'
on_main blocked 'git push origin @'
on_main allowed 'git push origin 12-some-branch'
rm -rf "$repo"

[ "$fail" -eq 0 ] && echo "git-guardrail tests: passed."
exit "$fail"
