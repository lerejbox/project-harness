const { isDeepStrictEqual } = require('node:util')

const text = x => typeof x === 'string' && x.trim() !== '' && x.trim() === x
const strings = xs => Array.isArray(xs) && Array.from(xs).every(text)
const sha = x => text(x) && /^[a-f0-9]{40}$/.test(x) && !/^0+$/.test(x)
const one = 'one-way-door', two = 'two-way-door'

function scopeOf(s) {
  const { repo, pr, author, implementers, head, base, tip, mergeBase, generation, definitions, scope } = s
  if (![repo, author, base, generation].every(text) || !Number.isSafeInteger(pr) || pr < 1 ||
      ![head,tip,mergeBase].every(sha) || !strings(implementers) || !implementers.length ||
      s.state !== 'open' || typeof s.draft !== 'boolean' || !strings(definitions) ||
      !strings(s.labels) || !['application','harness','mixed'].includes(scope)) {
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

function decide(s, door) {
  const labels = s.labels.map(x => x.toLowerCase()).filter(x => x === one || x === two)
  const status = labels.length === 1 && labels[0] === door ? 'current' : 'label-required'
  return {status, eligible:false}
}

module.exports = {scopeOf, classify, decide}
