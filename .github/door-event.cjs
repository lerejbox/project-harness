const { randomUUID } = require('node:crypto')
const { isDeepStrictEqual } = require('node:util')
const { scopeOf, classify, decide } = require('./door.cjs')

const events = new Set(['opened','synchronize','labeled','unlabeled','reopened',
  'edited','ready_for_review','converted_to_draft','checks_changed','base_changed'])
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

// Trusted host supplies complete snapshots and a new read-only reviewer per request.
async function assess(event, read, review) {
  if (!events.has(event)) return blocked('unknown event')
  let stage = 'read PR'
  try {
    const ticket = begin(await read())
    stage = 'independent assessment'
    const report = structuredClone(await review(structuredClone(ticket.request)))
    stage = 'refresh PR'
    return complete(ticket, report, await read())
  } catch {
    return blocked(stage)
  }
}

module.exports = { begin, complete, assess }
