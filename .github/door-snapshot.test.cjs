const test = require('node:test')
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { scopeOf } = require('./door.cjs')
const { snapshot } = require('./door-snapshot.cjs')
const { watch, runReview } = require('./door-review.cjs')

const head = 'a'.repeat(40), tip = 'b'.repeat(40), mergeBase = 'c'.repeat(40)
const repo = 'org/project'
const pull = {
  number: 7, state: 'open', draft: true, user: { login: 'author' },
  head: { sha: head, ref: 'topic', repo: { full_name: 'fork/project' } },
  base: { sha: tip, ref: 'main', repo: { full_name: repo } },
  labels: [{ name: 'two-way-door' }, { name: 'docs' }]
}

const file = 'docs/agents/one-way-doors.md'
function github(pages, events = () => [[]]) {
  return (command, args) => {
    assert.equal(command, 'gh')
    if (args.join(' ') === 'repo view --json nameWithOwner') return JSON.stringify({ nameWithOwner: repo })
    if (args.join(' ') === 'api repos/org/project/pulls?state=open&per_page=100 --paginate --slurp') {
      return JSON.stringify(pages())
    }
    if (args[1] === 'graphql') {
      assert.ok(args.includes('owner=org') && args.includes('name=project'))
      const query = args.find(value => value.startsWith('query='))
      assert.match(query, /timelineItems\(last:\s*1,\s*itemTypes:\s*\[LABELED_EVENT,\s*UNLABELED_EVENT\]/)
      const repository = {}
      for (const [, alias, number] of query.matchAll(/(p\d+):\s*pullRequest\(number:\s*(\d+)\)/g)) {
        const latest = events(Number(number)).flat().filter(e => ['labeled','unlabeled'].includes(e.event)).at(-1)
        const nodes = latest ? [{ id: String(latest.id) }] : []
        repository[alias] = { number: Number(number), state: 'OPEN', timelineItems: { nodes } }
      }
      return JSON.stringify({ data: { repository } })
    }
    const history = /^api repos\/org\/project\/issues\/(\d+)\/events --paginate --slurp$/.exec(args.join(' '))
    if (history) return JSON.stringify(events(Number(history[1])))
    assert.fail('unexpected GitHub request')
  }
}

test('the active session sees every open PR, including unlinked drafts beyond page one', async () => {
  const notices = []
  const run = github(() => [[{ ...pull, number: 5, draft: false }], [pull]])
  await watch(run, batch => notices.push(batch), async () => false)
  assert.deepEqual(notices, [[5, 7]])
})

test('discovery separates release candidates and returns retargeted PRs to door review', async () => {
  const dev = { sha: head, ref: 'dev', repo: { full_name: repo } }
  const candidate = { ...pull, head: dev }
  const notices = []
  let tick = 0
  const pages = () => [[
    { ...pull, number: 1, head: { ...pull.head, ref: 'dev' } },
    { ...pull, number: 2, head: { ...dev, ref: 'topic' } },
    { ...pull, number: 3, head: { ...dev, repo: null } }
  ], [tick === 2 ? { ...candidate, base: { ...pull.base, ref: 'other' } } : candidate]]
  await watch(github(pages), (review, release) => notices.push({ review, release }), async () => ++tick < 3)
  assert.deepEqual(notices, [
    { review: [1, 2, 3], release: [7] },
    { review: [7], release: [] }
  ])
})

test('two polls of twenty unchanged PRs need no full event histories', async () => {
  const page = Array.from({ length: 20 }, (_, i) => ({ ...pull, number: i + 1 }))
  const requests = { histories: 0, batches: 0 }
  const run = github(() => [page])
  const notices = []
  let polls = 0
  await watch((command, args) => {
    if (args[1]?.endsWith('/events')) requests.histories++
    if (args[1] === 'graphql') requests.batches++
    return run(command, args)
  }, batch => notices.push(batch), async () => ++polls < 2)
  assert.deepEqual(notices, [page.map(p => p.number)])
  assert.deepEqual(requests, { histories: 0, batches: 2 })
})

test('only new and changed PRs need fresh review, even after restoring a label', async () => {
  let tick = 0
  const notices = []
  const other = { ...pull, number: 5 }
  const pages = () => [[other, {
    ...pull,
    head: tick < 2 ? pull.head : { ...pull.head, sha: 'e'.repeat(40) },
    base: tick < 3 ? pull.base : { ...pull.base, sha: 'f'.repeat(40) }
  }]]
  const label = pull.labels[0]
  const events = pr => pr === 7 && tick >= 4
    ? [[{ id: 8, event: 'unlabeled', label }], [{ id: 9, event: 'labeled', label }]] : [[]]
  await watch(github(pages, events), batch => notices.push([tick, batch]), async () => ++tick < 6)
  assert.deepEqual(notices, [[0, [5, 7]], [2, [7]], [3, [7]], [4, [7]]])
})

function read({ first = pull, last = first, shallow = false, pages = [[]], later = pages, mode, paths = 'src/a\0', harness = '' } = {}) {
  let histories = 0, pulls = 0
  return snapshot(7, ['worker'], (command, args, input) => {
    if (command === 'gh') {
      if (args.join(' ') === 'repo view --json nameWithOwner') return JSON.stringify({ nameWithOwner: repo })
      if (args[0] === 'api' && args[1] === 'repos/org/project/pulls/7') return JSON.stringify(pulls++ ? last : first)
      if (args.join(' ') === 'api repos/org/project/issues/7/events --paginate --slurp') {
        return JSON.stringify(histories++ ? later : pages)
      }
    }
    if (command === 'git') {
      assert.equal(args[0], '--no-lazy-fetch')
      if (args.includes('--is-shallow-repository')) return String(shallow) + '\n'
      if (args.includes('merge-base') && args.slice(-2).join(' ') === tip + ' ' + head) return mergeBase + '\n'
      if (args.includes('diff') && args.includes('--no-renames') && args.includes('-z') &&
          args.slice(-3).join(' ') === mergeBase + ' ' + head + ' --') return paths
      if (args.includes('ls-tree') && args.at(-2) === tip && args.at(-1) === file) {
        return mode ? mode + ' blob ' + 'd'.repeat(40) + '\t' + file + '\0' : ''
      }
      if (args.includes('cat-file') && args.at(-1) === tip + ':' + file) return '# Risk\n\nBilling\n'
    }
    if (command === 'bash') {
      assert.deepEqual(args, ['.github/harness-files.sh'])
      assert.equal(input, paths.replaceAll('\0', '\n'))
      return harness
    }
    assert.fail('unexpected command ' + command + ' ' + args.join(' '))
  })
}

test('an open fork draft without an issue yields a manual review scope', () => {
  const s = read()
  const emptyHistory = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
  assert.equal(s.generation, emptyHistory)
  assert.deepEqual(scopeOf(s), {
    repo, pr: 7, author: 'author', implementers: ['worker'], head, base: 'main', tip,
    mergeBase, generation: emptyHistory, definitions: [], scope: 'application'
  })
  assert.deepEqual(s.labels, ['docs', 'two-way-door'])
  assert.deepEqual([s.state, s.draft, s.auto], ['open', true, false])
})

test('a rename across the harness boundary counts both names', () => {
  const harness = '.github/check\n'
  assert.equal(read({ paths: '.github/check\0src/$(name)\0', harness }).scope, 'mixed')
  assert.equal(read({ paths: '.github/check\0', harness }).scope, 'harness')
  for (const paths of ['', 'partial', 'x\ny\0', 'x\ry\0', 'bad\ufffd\0']) {
    assert.throws(() => read({ paths }), /paths/)
  }
})

function checkout(t) {
  const cwd = fs.mkdtempSync(join(require('node:os').tmpdir(), 'door-'))
  t.after(() => fs.rmSync(cwd, { recursive: true, force: true }))
  const env = { ...process.env, GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: join(cwd, 'empty') }
  for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_COMMON_DIR']) {
    delete env[name]
  }
  const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8' })
  const commit = () => {
    git('add', '.')
    git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', 'commit', '-qm', 'fixture')
    return git('rev-parse', 'HEAD').trim()
  }
  git('init', '-q')
  const bash = process.platform === 'win32'
    ? resolve(git('--exec-path').trim(), '../../../bin/bash.exe') : 'bash'
  const run = (command, args, input) => {
    if (command === 'git') return git(...args)
    assert.equal(command, 'bash')
    return execFileSync(bash, args, { cwd: resolve(__dirname, '..'), input, encoding: 'utf8' })
  }
  return { cwd, commit, run }
}

test('assignment leaves the watcher and an independent handoff current, unlike a restored label', async t => {
  const { cwd, commit, run } = checkout(t)
  fs.writeFileSync(join(cwd, 'note'), 'one')
  const base = commit()
  fs.writeFileSync(join(cwd, 'note'), 'two')
  const live = { ...pull, base: { ...pull.base, sha: base }, head: { ...pull.head, sha: commit() } }
  const label = pull.labels[0]
  const events = [{ id: 1, event: 'labeled', label }]
  const gh = github(() => [[live]], () => [events])
  const current = (pr, ids) => snapshot(pr, ids, (command, args, input) => {
    if (command !== 'gh') return run(command, args, input)
    if (args[1] === 'repos/org/project/pulls/7') return JSON.stringify(live)
    return gh(command, args)
  })
  const ticket = runReview(['start','7','worker'], current)
  const reply = { ...ticket.request, reviewer:'reader', fresh:true, independent:true,
    complete:true, reversible:true, customMatch:false, reason:'A revert restores the previous note.' }
  const finish = () => runReview(['finish','ticket','reader'], current, file => file ? ticket : reply)
  const notices = []
  let polls = 0
  await watch(gh, batch => notices.push(batch), async () => {
    if (++polls === 1) {
      events.push({ id: 2, event:'assigned' })
      live.updated_at = '2026-12-18T00:00:00Z'
      assert.equal(finish().status, 'current')
    } else if (polls === 2) {
      events.push({ id: 3, event:'unlabeled', label }, { id: 4, event:'labeled', label })
      assert.equal(finish().status, 'blocked')
    }
    return polls < 3
  })
  assert.deepEqual(notices, [[7],[7]])
})

test('a registry edit protects both newly listed files and removed base entries', t => {
  const { cwd, commit, run } = checkout(t)
  fs.mkdirSync(join(cwd, '.github'))
  const registry = join(cwd, '.github/harness-paths')
  const original = fs.readFileSync(join(__dirname, 'harness-paths'), 'utf8')
  fs.writeFileSync(registry, original)
  const base = commit()
  fs.writeFileSync(registry, original.replace(/^REVIEW\.md$/m, 'tsconfig.json'))
  fs.writeFileSync(join(cwd, 'REVIEW.md'), 'Review')
  fs.writeFileSync(join(cwd, 'tsconfig.json'), '{}')
  const proposed = commit()
  const result = snapshot(7, ['worker'], (command, args, input) => {
    if (command !== 'gh') return run(command, args, input)
    if (args[1] === 'repos/org/project/pulls/7') {
      return JSON.stringify({ ...pull, base: { ...pull.base, sha: base }, head: { ...pull.head, sha: proposed } })
    }
    return github()(command, args)
  })
  assert.equal(result.scope, 'harness')
})

test('custom definitions come from a regular file at the base tip', () => {
  assert.deepEqual(read({ mode: '100644' }).definitions, ['# Risk\n\nBilling'])
  assert.throws(() => read({ mode: '120000' }), /definitions/)
})

test('a label removal and restoration on a later page invalidates a review', () => {
  const label = { name: 'two-way-door' }
  const pages = [[{ id: 1, event: 'labeled', label }]]
  const later = [...pages, [{ id: 2, event: 'unlabeled', label }, { id: 3, event: 'labeled', label }]]
  assert.notEqual(read({ pages }).generation, read({ pages: later }).generation)
  assert.throws(() => read({ pages, later }), /changed/)
  for (const partial of [[], [null], [...pages, ...pages], [[{ event: 'labeled' }]]]) {
    assert.throws(() => read({ pages: partial }), /events/)
  }
})

test('only a stable open PR with full local history yields a snapshot', () => {
  for (const change of [
    { head: { ...pull.head, sha: 'e'.repeat(40) } },
    { base: { ...pull.base, sha: 'f'.repeat(40) } },
    { labels: [] }, { draft: false }, { state: 'closed' }, { number: 8 }
  ]) {
    assert.throws(() => read({ last: { ...pull, ...change } }), /PR/)
  }
  assert.throws(() => read({ first: { ...pull, state: 'closed' } }), /open PR/)
  assert.throws(() => read({ shallow: true }), /history/)
})
