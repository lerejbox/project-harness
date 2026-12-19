#!/usr/bin/env bash
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. .github/offline.sh "$work"
tool="$PWD/.github/issue-drafts.cjs"
git init -q "$work/repo"
if (cd "$work/repo" && printf 'Title\n\nKeep this' | node "$tool" save index new); then
  echo 'Reserved index accepted as a draft' >&2
  exit 1
fi

outer=$(git -C "$work/repo" rev-parse --show-toplevel)
GIT_DIR="$outer/.git" GIT_WORK_TREE="$outer" node --test --test-name-pattern='linked sessions' .github/issue-drafts.test.cjs || exit 1
if git -C "$work/repo" rev-parse --verify HEAD 2>/dev/null; then
  echo 'Draft tests committed into the calling repository' >&2
  exit 1
fi

check_creation() {
  node - "$work/repo" "$1" <<'JS'
const {run} = require('./.github/issue-drafts.cjs')
const fs = require('node:fs')
const path = require('node:path')
const assert = require('node:assert/strict')
const [, , cwd, label] = process.argv
const dir = path.join(cwd, '.git', 'issue-drafts')
fs.mkdirSync(dir, {recursive:true})
fs.writeFileSync(path.join(dir, 'task.md'), 'Unique\n\nBody')
const pin = run(['list'], null, cwd).split(' ').pop()
const url = 'https://github.com/acme/tool/issues/2000'
const issues = Array.from({length:1000}, (_, i) => ({title:'Other ' + i}))
const result = run(['publish', 'task', pin, 'acme/tool', 'new', label], args => {
  if (args[1] === 'list') return JSON.stringify(issues.slice(0, Number(args[args.indexOf('--limit') + 1])))
  if (args[1] === 'create') {
    assert.equal(args[args.indexOf('--label') + 1], label)
    return url
  }
  return JSON.stringify({url, state:'OPEN', title:'Unique', body:'Body'})
}, cwd)
assert.equal(result, url)
JS
}
check_creation feature
grep -E 'Building or fixing.*#local-drafts.*no matching draft.*live issue.*implement/SKILL.md' AGENTS.md || {
  echo 'Direct builds need discovery and an empty-catalog path to a live issue' >&2
  exit 1
}
sed -n '/^### Capture/,/^### Publish/p' docs/agents/issue-tracker.md | grep -E 'Writing an issue.*text only.*publication' || {
  echo 'Keep live issue actions outside the capture instructions' >&2
  exit 1
}
check_creation enhancement
