const test = require('node:test')
const assert = require('node:assert/strict')
const { spawnSync } = require('node:child_process')
const { mkdtempSync, writeFileSync, rmSync } = require('node:fs')
const { join } = require('node:path')

function fixture(t, input) {
  const cwd = mkdtempSync(join(__dirname, 'reviewer-'))
  t.after(() => rmSync(cwd, { recursive: true, force: true }))
  const run = (...args) => spawnSync(process.execPath, [join(__dirname, 'reviewer.cjs'), ...args],
    { cwd, input, encoding: 'utf8' })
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
      assert.doesNotMatch(result.stderr, /private-marker/)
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

test('only inheritance can proceed without settings evidence and mismatches always stop', () => {
  const { confirm } = require('./reviewer.cjs')
  const saved = 'codex=session\nclaude=sample:high\n'
  const pair = { model: 'sample', effort: 'high' }
  const request = { provider: 'codex', axis: 'Standards', id: 'a' }
  const check = (session, observed) => confirm.launch(saved, 'both', request, session, observed)
  assert.throws(() => check())
  for (const key of Object.keys(request)) {
    for (const invalid of [undefined, null, '', ' ', 4, 'wrong']) {
      assert.throws(() => check(pair, { ...request, ...pair, [key]: invalid }))
    }
  }
  for (const id of [undefined, null, '', ' ', 4, ' child', 'child\n']) {
    assert.throws(() => confirm.launch(saved, 'both', { ...request, id }, pair, { ...request, id, ...pair }))
  }
  assert.equal(check(pair, { ...request, model: 'sample' }), 'unverified')
  assert.equal(check(pair, { ...request, ...pair }), 'verified')
  assert.throws(() => check(pair, { ...request, effort: 'low' }))
  assert.throws(() => check(null, { provider: 'claude' }))
  for (const fixed of [{ ...request, explicit: pair }, { provider: 'claude', axis: 'Issue', id: 'b' }]) {
    const launch = observed => confirm.launch(saved, 'both', fixed, null, observed)
    const proof = { provider: fixed.provider, axis: fixed.axis, id: fixed.id, ...pair }
    assert.equal(launch(proof), 'verified')
    assert.throws(() => launch())
    for (const key of Object.keys(proof)) {
      assert.throws(() => launch({ ...proof, [key]: undefined }))
      assert.throws(() => launch({ ...proof, [key]: 'wrong' }))
    }
  }
})

test('select uses only the current agent for Standards and Issue and honors a complete Codex pair', t => {
  const { save, ok, rejects } = fixture(t)
  save('both', 'codex=session\nclaude=sample:high\n')
  save('fixed', 'codex=other:low\n')
  for (const axis of ['Standards', 'Issue']) {
    const args = ['select', 'both', 'both', 'codex', axis]
    assert.deepEqual(JSON.parse(ok(...args)), {})
    assert.deepEqual(JSON.parse(ok(...args, 'custom', 'low')), { model: 'custom', effort: 'low' })
    assert.deepEqual(JSON.parse(ok('select', 'both', 'both', 'claude', axis)), { model: 'sample', effort: 'high' })
    assert.deepEqual(JSON.parse(ok('select', 'claude', '-', 'claude', axis)), {})
    rejects(...args, 'partial')
    rejects('select', 'codex', 'fixed', 'codex', axis, 'custom', 'low')
    rejects('select', 'both', 'both', 'claude', axis, 'custom', 'low')
  }
  rejects('select', 'codex', 'fixed', 'claude', 'Issue')
  rejects('select', 'both', 'both', 'unknown', 'Issue')
  rejects('select', 'both', 'both', 'codex', 'Security')
  rejects('select', 'both', 'missing', 'codex', 'Issue')
})

test('launch checks the selected pair against the assigned child on stdin', t => {
  const session = { model: 'sample', effort: 'high' }
  const observed = { provider: 'codex', axis: 'Issue', id: 'fresh', ...session }
  const { save, ok, rejects } = fixture(t, JSON.stringify({ session, observed }))
  const args = ['launch', 'both', '-', 'codex', 'Issue', 'fresh']
  assert.equal(ok(...args), 'verified\n')
  assert.equal(ok(...args, 'sample', 'high'), 'verified\n')
  rejects(...args, 'sample')
  rejects(...args, 'sample', 'low')
  rejects(...args, 'alias', 'high')
  rejects('launch', 'both', '-', 'codex', 'Issue', 'stale')
  rejects('launch', 'both', '-', 'codex', 'Standards', 'fresh')
  rejects('launch', 'both', '-', 'claude', 'Issue', 'fresh')
  save('fixed', 'codex=sample:low\n')
  rejects('launch', 'codex', 'fixed', 'codex', 'Issue', 'fresh')
  const incomplete = fixture(t, JSON.stringify({ session: null, observed }))
  assert.equal(incomplete.ok(...args), 'unverified\n')
  assert.equal(incomplete.ok(...args, 'sample', 'high'), 'verified\n')
})

test('launch rejects malformed or ambiguous evidence without echoing it', t => {
  const observed = { provider: 'claude', axis: 'Standards', id: 'fresh' }
  const reject = input => fixture(t, input).rejects('launch', 'claude', '-', 'claude', 'Standards', 'fresh')
  reject('private-marker')
  reject(JSON.stringify({ observed }))
  reject(JSON.stringify({ observed, session: 'private-marker' }))
  reject(JSON.stringify({ observed, session: null, request: 'private-marker' }))
  reject(JSON.stringify({ observed: { ...observed, model: 'private-marker' }, session: { model: 'other' } }))
})

test('missing inherited settings never mask invalid evidence or another mismatch', t => {
  const observed = { provider: 'claude', axis: 'Standards', id: 'fresh' }
  const args = ['launch', 'claude', '-', 'claude', 'Standards', 'fresh']
  const launch = (session, child) => fixture(t, JSON.stringify({ session, observed: { ...observed, ...child } }))
  assert.equal(launch(null, {}).ok(...args), 'unverified\n')
  launch({}, { effort: false }).rejects(...args)
  launch({ model: ' ' }, {}).rejects(...args)
  launch({ effort: 'high' }, { effort: 'low' }).rejects(...args)
  launch(null, {}).rejects(...args.slice(0, -1))
  const fixed = launch(null, { model: 'sample', effort: 'high' })
  fixed.save('saved', 'claude=sample:high\n')
  assert.equal(fixed.ok('launch', 'claude', 'saved', ...args.slice(3)), 'verified\n')
})

test('verify and rerun reject corrupt records, verify also detects changed choices', t => {
  const { save, ok, rejects } = fixture(t)
  const rows = 'codex=example:xhigh\nclaude=session\n'
  save('planned', rows)
  save('actual', rows)
  assert.equal(ok('verify', 'both', 'actual', 'planned'), '')
  save('actual', 'codex=session\nclaude=session\n')
  assert.equal(ok('verify', 'both', 'actual'), '')
  rejects('verify', 'both', 'actual', 'planned')
  rejects('verify', 'both', 'actual', 'planned', 'extra')
  for (const path of ['missing', '.']) rejects('verify', 'both', path)
  for (const bad of [rows.trim(), rows + 'claude=session\n', 'codex=session\n',
    'claude=session\ncodex=session\n', rows.replace('example', '--flag')]) {
    save('bad', bad)
    rejects('verify', 'both', 'bad')
    rejects('plan', 'both', 'both', 'bad')
  }
})
