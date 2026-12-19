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
  // Keep the test process and all its children in the disposable repository.
  for (const key of Object.keys(process.env)) {
    if (key.startsWith('GIT_')) delete process.env[key]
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

function publication(t) {
  const { main, folder, root } = fixture(t)
  const pin = main(sample, 'save', 'review', 'new')
  const other = main(sample, 'save', 'setup', 'new')
  const url = 'https://github.com/acme/tool/issues/12'
  const live = { url, title: 'Choose a reviewer', body: 'Prior content', state: 'OPEN', updatedAt: 'v1' }
  const calls = []
  function publish(args, gh) {
    const { run } = require('./issue-drafts.cjs')
    return run(['publish', ...args], (flags, input) => {
      calls.push(flags[1])
      return gh(flags, input)
    }, root)
  }
  return { main, folder, pin, other, live, calls, publish, url }
}

test('a revised second draft survives a lost create response and verified retry', t => {
  const { main, folder, pin, other, live, calls, publish, url } = publication(t)
  const create = ['review', pin, 'acme/tool', 'new', 'feature,harness']
  main(sample + ' instead', 'save', 'setup', other)
  assert.throws(() => publish(create, (flags, body) => {
    if (flags[1] === 'list') return '[]'
    assert.equal(flags[1], 'create')
    assert.ok(flags.includes('feature,harness'))
    assert.equal(body, '## To-dos\n\n- [ ] Use Claude')
    live.body = body
    throw Error('lost response')
  }), /lost response/)
  assert.throws(() => publish(create, () => '[]'), /uncertain/)
  assert.equal(publish(['review', pin, 'acme/tool', '12', 'verify'], () => JSON.stringify(live)), url)
  assert.deepEqual(calls, ['list', 'create', 'view'])
  assert.throws(() => publish(['setup', other, 'acme/tool', 'new', 'bug']), /changed/)
  assert.match(main('', 'list'), /^\- \[setup\]/)
  assert.deepEqual(fs.readdirSync(folder).sort(), ['INDEX.md', 'setup.md'])
})

test('existing issues require a current snapshot and complete readback', t => {
  const { main, folder, pin, other, live, calls, publish, url } = publication(t)
  const args = ['review', pin, 'acme/tool', '12']
  const view = () => JSON.stringify(live)
  assert.throws(() => publish([...args, 'old'], view), /changed/)
  assert.throws(() => publish([...args, 'verify'], view), /differ/)
  assert.throws(() => publish(['review', pin, 'acme/tool', 'new', 'bug'], () => JSON.stringify([live])), /existing/)
  assert.deepEqual(calls, ['view', 'view', 'list'])
  assert.throws(() => publish([...args, 'v1'], () => { throw Error('login') }), /login/)
  assert.throws(() => publish([...args, 'v1'], flags => flags[1] === 'edit' ? url : view()), /differ/)
  assert.ok(main('', 'list').includes(pin))
  publish([...args, 'v1'], (flags, input) => {
    if (flags[1] === 'view') return view()
    assert.equal(flags[1], 'edit')
    live.body = input
    return url
  })
  assert.equal(publish(['setup', other, 'acme/tool', '12', 'verify'], view), url)
  assert.equal(fs.existsSync(folder), false)
})

test('a draft changed during verification remains recoverable', t => {
  const { main, folder, pin, live, publish } = publication(t)
  live.body = sample.split('\n\n').slice(1).join('\n\n')
  assert.throws(() => publish(['review', pin, 'acme/tool', '12', 'verify'], () => {
    fs.appendFileSync(path.join(folder, 'review.md'), 'Correction')
    return JSON.stringify(live)
  }), /changed/)
  assert.match(main('', 'list'), /review.md/)
  assert.ok(!main('', 'list').includes(pin))
})

test('interrupted index replacement recovers pending drafts without a second write', t => {
  const { folder, pin, live, publish, main, calls } = publication(t)
  fs.writeFileSync(path.join(folder, 'unrelated.txt'), 'keep')
  const temporary = path.join(folder, 'INDEX.md.tmp')
  live.body = '## To-dos\n\n- [ ] Use Claude'
  assert.throws(() => publish(['review', pin, 'acme/tool', '12', 'verify'], () => {
    fs.writeFileSync(temporary, 'interrupted')
    return JSON.stringify(live)
  }), /EEXIST/)
  assert.match(main('', 'list'), /^\- \[setup\].*$/)
  assert.equal(fs.readFileSync(path.join(folder, 'unrelated.txt'), 'utf8'), 'keep')
  assert.deepEqual(calls, ['view'])
})
