const { randomUUID } = require('node:crypto')
const { isDeepStrictEqual } = require('node:util')
const { scopeOf, classify, decide } = require('./door.cjs')

const events = new Set(['opened','synchronize','labeled','unlabeled','reopened',
  'edited','ready_for_review','converted_to_draft','checks_changed','base_changed'])
const blocked = reason => ({status:'blocked', eligible:false, action:'owner', reason})

// Trusted host supplies complete snapshots and a new read-only reviewer per request.
exports.assess = async function assess(event, read, review) {
  if (!events.has(event)) return blocked('unknown event')
  let stage = 'read PR'
  try {
    const before = structuredClone(await read())
    const request = {id:randomUUID(), scope:scopeOf(before)}
    stage = 'independent assessment'
    const report = structuredClone(await review(structuredClone(request)))
    const door = classify(request, report)
    if (!door) return blocked(stage)
    stage = 'refresh PR'
    const now = structuredClone(await read())
    if (!isDeepStrictEqual(request.scope, scopeOf(now)) ||
        !isDeepStrictEqual(before.labels, now.labels)) return blocked('PR changed')
    stage = 'evaluate safeguards'
    return {...decide(now, door), door, action:'owner', ...request, labels:now.labels, reviewer:report.reviewer}
  } catch {
    return blocked(stage)
  }
}
