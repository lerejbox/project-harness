const { createHash } = require('node:crypto')
const fs = require('node:fs')
const { tmpdir } = require('node:os')
const { join } = require('node:path')
const { scopeOf } = require('./door.cjs')

function harnessMatches(git, run, mergeBase, head, paths) {
  const input = paths.join('\n') + '\n'
  const registry = '.github/harness-paths'
  if (!paths.includes(registry)) return run('bash', ['.github/harness-files.sh'], input)

  // Mark additions separately from the +++ header. Keep every trusted base entry.
  const patch = git('diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--no-color',
    '--unified=0', '--output-indicator-new=>', mergeBase, head, '--', registry)
  if (/[\0\ufffd]/.test(patch) || /^Binary files /m.test(patch)) throw Error('invalid harness registry')
  const added = patch.split('\n').filter(line => line.startsWith('>')).map(line => line.slice(1))
  const dir = fs.mkdtempSync(join(tmpdir(), 'door-'))
  try {
    const script = join(dir, 'harness-files.sh')
    fs.copyFileSync(join(__dirname, 'harness-files.sh'), script)
    fs.copyFileSync(join(__dirname, 'harness-paths'), join(dir, 'harness-paths'))
    fs.appendFileSync(join(dir, 'harness-paths'), '\n' + added.join('\n') + '\n')
    return run('bash', [script], input)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

function changedScope(git, run, mergeBase, head) {
  // Disabling rename detection exposes the deletion and addition separately.
  const raw = git('diff', '--no-ext-diff', '--no-textconv', '--ignore-submodules=none',
    '--no-renames', '--name-only', '-z', mergeBase, head, '--')
  const paths = raw.split('\0')
  if (paths.pop() !== '' || !paths.length || paths.some(p => !p || /[\r\n\ufffd]/.test(p))) {
    throw Error('ambiguous changed paths')
  }
  const remaining = new Set(paths)
  const matches = harnessMatches(git, run, mergeBase, head, paths).split('\n')
  if (remaining.size !== paths.length || matches.pop() !== '' || matches.some(p => !remaining.delete(p))) {
    throw Error('inconsistent harness paths')
  }
  return !matches.length ? 'application' : remaining.size ? 'mixed' : 'harness'
}

function definitionsAt(git, tip) {
  const file = 'docs/agents/one-way-doors.md'
  const entry = git('ls-tree', '-z', tip, file)
  if (!entry) return []
  if (!/^100(644|755) blob [a-f0-9]{40}\t/.test(entry)) throw Error('invalid definitions file')
  const text = git('cat-file', 'blob', tip + ':' + file).trim()
  if (/[\0\ufffd]/.test(text)) throw Error('invalid definitions text')
  return text ? [text] : []
}

function eventDigest(gh, repo, pr) {
  const pages = gh('api', 'repos/' + repo + '/issues/' + pr + '/events', '--paginate', '--slurp')
  if (!Array.isArray(pages) || !pages.length || !pages.every(Array.isArray)) {
    throw Error('incomplete PR events')
  }
  const seen = new Set()
  const digest = createHash('sha256')
  for (const page of pages) {
    for (const e of page) {
      if (!Number.isSafeInteger(e?.id) || e.id < 1 || seen.has(e.id) ||
          typeof e.event !== 'string' || !e.event.trim() ||
          (['labeled', 'unlabeled'].includes(e.event) && !e.label?.name?.trim())) {
        throw Error('invalid PR events')
      }
      seen.add(e.id)
      digest.update(JSON.stringify([e.id, e.event, e.label?.name]))
    }
  }
  return digest.digest('hex')
}

function identity(gh, repo, pr) {
  return pullIdentity(gh('api', 'repos/' + repo + '/pulls/' + pr), repo, pr)
}

function pullIdentity(p, repo, pr) {
  const { state, draft, head: { sha: head }, base: { ref: base, sha: tip } } = p
  if (p.number !== pr || p.base.repo.full_name !== repo || state !== 'open' ||
      typeof draft !== 'boolean' || !Array.isArray(p.labels) ||
      ![head, tip].every(x => typeof x === 'string' && /^[a-f0-9]{40}$/.test(x))) {
    throw Error('expected an open PR with both commits')
  }
  return {
    author: p.user.login, head, base, tip, state, draft,
    labels: p.labels.map(label => label.name).sort(),
    headRepo: p.head.repo?.full_name, headRef: p.head.ref, updated: p.updated_at
  }
}

function repository(gh) {
  const repo = gh('repo', 'view', '--json', 'nameWithOwner').nameWithOwner
  if (typeof repo !== 'string' || !/^[\w.-]+\/[\w.-]+$/.test(repo)) throw Error('invalid repository')
  return repo
}

function openPulls(run) {
  const gh = (...args) => JSON.parse(run('gh', args))
  const repo = repository(gh)
  const pages = gh('api', 'repos/' + repo + '/pulls?state=open&per_page=100', '--paginate', '--slurp')
  if (!Array.isArray(pages) || !pages.length || !pages.every(Array.isArray)) throw Error('incomplete PR list')
  const open = new Map()
  for (const pull of pages.flat()) {
    const pr = pull.number
    if (!Number.isSafeInteger(pr) || pr < 1 || open.has(pr)) throw Error('invalid open PR')
    const { head, base, tip, labels, author, draft } = pullIdentity(pull, repo, pr)
    const generation = eventDigest(gh, repo, pr)
    open.set(pr, JSON.stringify([repo, author, head, base, tip, draft, labels, generation]))
  }
  return open
}

function snapshot(pr, implementers, run) {
  if (!Number.isSafeInteger(pr) || pr < 1) throw Error('invalid PR number')
  const gh = (...args) => JSON.parse(run('gh', args))
  const git = (...args) => run('git', ['--no-lazy-fetch', '--no-replace-objects', ...args])
  const repo = repository(gh)
  const first = identity(gh, repo, pr)
  const { author, head, base, tip, labels, state, draft } = first
  const generation = eventDigest(gh, repo, pr)
  if (git('rev-parse', '--is-shallow-repository').trim() !== 'false') throw Error('need full history')
  const mergeBase = git('merge-base', '--all', tip, head).trim()
  if (!/^[a-f0-9]{40}$/.test(mergeBase)) throw Error('expected one merge base')
  const s = {
    repo, pr, author, implementers, head, base, tip, mergeBase,
    generation, definitions: definitionsAt(git, tip), scope: changedScope(git, run, mergeBase, head),
    labels, state, draft, auto: false
  }
  scopeOf(s)
  if (eventDigest(gh, repo, pr) !== generation) throw Error('PR events changed')
  if (JSON.stringify(identity(gh, repo, pr)) !== JSON.stringify(first)) throw Error('PR changed')
  return s
}

module.exports = { snapshot, openPulls }
