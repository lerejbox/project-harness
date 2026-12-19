const { randomUUID } = require('node:crypto')
const { isDeepStrictEqual } = require('node:util')
const { scopeOf, classify, decide } = require('./door.cjs')

const blocked = reason => ({status:'blocked', eligible:false, action:'owner', reason})

// Only request goes to the reviewer. Keep labels and draft status with the caller.
function begin(snapshot) {
  const before = structuredClone(snapshot)
  return { request: { id: randomUUID(), scope: scopeOf(before) }, labels: before.labels, draft: before.draft }
}

function complete({request, labels, draft}, report, now) {
  const door = classify(request, report)
  if (!door) return blocked('independent assessment')
  if (typeof draft !== 'boolean' || draft !== now.draft || !isDeepStrictEqual(request.scope, scopeOf(now)) ||
      !isDeepStrictEqual(labels, now.labels)) return blocked('PR changed')
  return {...decide(now, door), door, action:'owner', ...request, labels:now.labels, reviewer:report.reviewer}
}

module.exports = { begin, complete }
