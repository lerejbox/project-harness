const test = require('node:test')
const assert = require('node:assert/strict')
const { spawnSync } = require('node:child_process')
const { mkdtempSync, writeFileSync, rmSync } = require('node:fs')
const { join } = require('node:path')

function fixture(t) {
  const cwd = mkdtempSync(join(__dirname, 'reviewer-'))
  t.after(() => rmSync(cwd, { recursive: true, force: true }))
  const run = (...args) => spawnSync(process.execPath, [join(__dirname, 'reviewer.cjs'), ...args],
    { cwd, encoding: 'utf8' })
  return {
    save: (name, data) => writeFileSync(join(cwd, name), data),
    ok(...args) {
      const result = run(...args)
      assert.equal(result.status, 0, result.stderr)
      return result.stdout
    },
    rejects(...args) {
      const result = run(...args)
      assert.equal(result.status, 1)
      assert.equal(result.stdout, '')
      assert.match(result.stderr, /reviewer/i)
    }
  }
}

test('reruns preserve fixed choices, add session defaults and require reset before removal', t => {
  const { save, ok, rejects } = fixture(t)
  const first = ok('plan', 'claude', '-', '-', 'claude=sample-1:high')
  assert.equal(first, 'claude=sample-1:high\n')
  save('first', first)
  const both = ok('plan', 'both', 'claude', 'first')
  assert.equal(both, 'codex=session\n' + first)
  save('both', both)
  rejects('plan', 'codex', 'both', 'both')
  save('reset', ok('plan', 'both', 'both', 'both', 'claude=session'))
  assert.equal(ok('plan', 'codex', 'both', 'reset'), 'codex=session\n')
  for (const changes of [['codex=a'], ['claude=session'], ['codex=session', 'codex=x:low'],
    ['codex=session:high'], ['codex=$(echo):low']]) {
    rejects('plan', 'codex', '-', '-', ...changes)
  }
})
