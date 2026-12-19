const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { execFileSync } = require('node:child_process')

const sample = 'Choose a reviewer\n\n## To-dos\n\n- [ ] Use Claude'
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'drafts-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  function run(cwd, input, ...args) {
    return execFileSync(process.execPath, [path.join(__dirname, 'issue-drafts.cjs'), ...args],
      { cwd, input, encoding: 'utf8', stdio: 'pipe' }).trim()
  }
  function git(...args) {
    execFileSync('git', args, { cwd: root, stdio: 'pipe' })
  }
  git('init')
  git('-c', 'user.name=Test', '-c', 'user.email=test@example.org', 'commit', '--allow-empty', '-m', 'start')
  git('worktree', 'add', '--detach', 'linked')
  return { root, folder: path.join(root, '.git', 'issue-drafts'),
    main: run.bind(null, root), linked: run.bind(null, path.join(root, 'linked')) }
}

test('linked sessions resume independent problems and reject stale corrections', t => {
  const { main, linked, folder } = fixture(t)
  const first = main(sample, 'save', 'review', 'new')
  linked(sample, 'save', 'setup', 'new')
  const changed = sample.replace('Claude', 'inherit')
  const latest = linked(changed, 'save', 'review', first)
  assert.throws(() => main(sample, 'save', 'review', first), /changed/)
  assert.throws(() => main(sample, 'save', '../escape', 'new'))
  assert.equal(fs.readFileSync(path.join(folder, 'review.md'), 'utf8').trim(), changed)
  fs.unlinkSync(path.join(folder, 'INDEX.md'))
  const index = main('', 'list')
  assert.ok(index.includes(latest))
  assert.equal(index, fs.readFileSync(path.join(folder, 'INDEX.md'), 'utf8').trim())
  assert.deepEqual(index.match(/\(\w+\.md\)/g), ['(review.md)', '(setup.md)'])
  assert.equal(fixture(t).main('', 'list'), '')
})
