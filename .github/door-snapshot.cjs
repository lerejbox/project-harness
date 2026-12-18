const { createHash } = require('node:crypto')
const { scopeOf } = require('./door.cjs')

function snapshot(pr, implementers, run) {
  if (!Number.isSafeInteger(pr) || pr < 1) throw Error('invalid PR number')
  const gh = (...args) => JSON.parse(run('gh', args))
  const git = (...args) => run('git', ['--no-lazy-fetch', '--no-replace-objects', ...args])
  const repo = gh('repo', 'view', '--json', 'nameWithOwner').nameWithOwner
  if (typeof repo !== 'string' || !/^[\w.-]+\/[\w.-]+$/.test(repo)) throw Error('invalid repository')
  const p = gh('api', 'repos/' + repo + '/pulls/' + pr)
  const { state, draft, head: { sha: head }, base: { ref: base, sha: tip } } = p
  if (p.number !== pr || p.base.repo.full_name !== repo || state !== 'open' ||
      typeof draft !== 'boolean' || !Array.isArray(p.labels) ||
      ![head, tip].every(x => typeof x === 'string' && /^[a-f0-9]{40}$/.test(x))) {
    throw Error('expected an open PR with both commits')
  }
  const labels = p.labels.map(label => label.name).sort()
  const pages = gh('api', 'repos/' + repo + '/issues/' + pr + '/events', '--paginate', '--slurp')
  const generation = createHash('sha256').update(JSON.stringify(pages)).digest('hex')
  if (git('rev-parse', '--is-shallow-repository').trim() !== 'false') throw Error('need full history')
  const mergeBase = git('merge-base', '--all', tip, head).trim()
  if (!/^[a-f0-9]{40}$/.test(mergeBase)) throw Error('expected one merge base')
  const s = {
    repo, pr, author: p.user.login, implementers, head, base, tip, mergeBase,
    generation, definitions: [], scope: 'application', labels, state, draft, auto: false
  }
  scopeOf(s)
  return s
}

module.exports = { snapshot }
