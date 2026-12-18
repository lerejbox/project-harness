const { isDeepStrictEqual } = require('node:util')

const text = x => typeof x === 'string' && x.trim() !== '' && x.trim() === x
const strings = xs => Array.isArray(xs) && Array.from(xs).every(text)
const sha = x => text(x) && /^[a-f0-9]{40}$/.test(x) && !/^0+$/.test(x)
const one = 'one-way-door', two = 'two-way-door'

function scopeOf(s) {
  const { repo, pr, author, implementers, head, base, tip, mergeBase, generation, definitions, scope } = s
  if (![repo, author, base, generation].every(text) || !Number.isSafeInteger(pr) || pr < 1 ||
      ![head,tip,mergeBase].every(sha) || !strings(implementers) || !implementers.length ||
      !strings(definitions) || !strings(s.labels) || !['application','harness','mixed'].includes(scope)) {
    throw Error('incomplete scope')
  }
  return { repo, pr, author, implementers, head, base, tip, mergeBase, generation, definitions, scope }
}

function classify(request, report) {
  const { author, implementers, definitions } = request.scope
  const fields = ['id','scope','reviewer','fresh','independent','complete','reversible','customMatch','reason']
  if (!report || Object.keys(report).some(key => !fields.includes(key)) ||
      report.id !== request.id || !isDeepStrictEqual(report.scope, request.scope) ||
      report.fresh !== true || report.independent !== true || report.complete !== true ||
      !text(report.reviewer) || !text(report.reason) ||
      [author,...implementers].some(id => id.toLowerCase() === report.reviewer.toLowerCase()) ||
      typeof report.reversible !== 'boolean' || typeof report.customMatch !== 'boolean' ||
      (report.customMatch && !definitions.length)) return null
  return report.reversible && !report.customMatch ? two : one
}

function checksPassed(s) {
  if (!strings(s.required) || !Array.isArray(s.checks)) return false
  for (const name of new Set(['Check','Harness',...s.required])) {
    const matches = s.checks.filter(check => check.name === name)
    if (matches.length !== 1) return false
    const [run] = matches
    if (run.repo !== s.repo || run.pr !== s.pr || run.base !== s.base ||
        run.head !== s.head || run.tip !== s.tip || run.trusted !== true ||
        run.latest !== true || run.result !== 'success') return false
  }
  return true
}

function decide(s, door) {
  const labels = s.labels.map(x => x.toLowerCase()).filter(x => x === one || x === two)
  if (labels.length !== 1 || labels[0] !== door) return {status:'label-required', eligible:false}
  const eligible = door === two && s.auto === true && s.scope === 'application' &&
    s.state === 'open' && s.draft === false && s.base === s.defaultBranch &&
    s.mergeBase === s.tip && s.head !== s.tip && s.mergeable === true &&
    s.protectionsVerified === true && s.reviewsSatisfied === true && checksPassed(s)
  return {status:'current', eligible}
}

module.exports = {scopeOf, classify, decide}
