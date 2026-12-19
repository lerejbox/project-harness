const test = require('node:test')
const assert = require('node:assert/strict')
const { runReview } = require('./door-review.cjs')

const H = 'a'.repeat(40), B = 'b'.repeat(40)
function snapshot() {
  return {
    repo: 'org/project', pr: 7, author: 'author', implementers: ['worker'],
    head: H, base: 'main', tip: B, mergeBase: B, defaultBranch: 'main',
    generation: 'event-14', labels: ['docs', 'two-way-door'], definitions: [],
    scope: 'application', state: 'open', draft: false, mergeable: true,
    auto: false, protectionsVerified: true, reviewsSatisfied: true,
    required: ['Build'], checks: ['Check','Harness','Build'].map(name =>
      ({ name, repo:'org/project', pr:7, base:'main', head: H, tip: B,
        trusted: true, latest: true, result: 'success' }))
  }
}
function response(request) {
  return {
    id: request.id, reviewer: 'reader', fresh: true, independent: true,
    complete: true, scope: request.scope, reversible: true, customMatch: false,
    reason: 'Reverting restores the previous display.'
  }
}
function run(change = {}, reply = response, after = {}, reviewer = 'reader') {
  const first = { ...snapshot(), ...change }
  const ticket = runReview(['start','7','worker'], () => first)
  return runReview(['finish','ticket',reviewer], () => ({...first, ...after}),
    file => file === 'ticket' ? ticket : reply(structuredClone(ticket.request)))
}

test('PRs without an issue still require a fresh independent verdict every time', () => {
  const ids = new Set()
  for (let i = 0; i < 2; i++) {
    const result = run({}, request => {
      assert.equal(request.labels, undefined)
      ids.add(request.id)
      return response(request)
    })
    assert.equal(result.status, 'current')
    assert.equal(result.door, 'two-way-door')
    assert.equal(result.eligible, false)
  }
  assert.equal(ids.size, 2)
})

test('manual handoff never recommends automatic merging, even with passing checks', () => {
  const read = () => ({...snapshot(), auto:true})
  const ticket = runReview(['start','7','worker'], read)
  const result = runReview(['finish','ticket','reader'], read,
    file => file === 'ticket' ? ticket : response(ticket.request))
  assert.equal(result.status, 'current')
  assert.equal(result.eligible, false)
  assert.equal(result.action, 'owner')
  assert.equal(result.scope.head, H)
})

test('custom definitions or irreversible effects independently require owner merge', () => {
  for (const custom of [true,false]) {
    const result = run({labels:['one-way-door'], definitions:['Send receipts']}, req => {
      assert.deepEqual(req.scope.definitions, ['Send receipts'])
      return {...response(req), customMatch:custom, reversible:custom, reason:'Receipts persist.'}
    })
    assert.equal(result.status, 'current')
    assert.equal(result.door, 'one-way-door')
    assert.equal(result.eligible, false)
  }
})

test('missing, duplicate, conflicting and wrong labels require correction', () => {
  for (const labels of [[],['one-way-door'],['two-way-door','two-way-door'],['one-way-door','two-way-door']]) {
    let calls = 0
    const result = run({labels}, req => { calls++; return response(req) })
    assert.equal(calls,1)
    assert.equal(result.status,'label-required')
    assert.equal(result.door,'two-way-door')
    assert.equal(result.eligible,false)
  }
})

test('no self review, cached, partial, unknown, failed or misbound verdict', () => {
  for (const change of [{reviewer:'author'}, {reviewer:'WORKER'}, {reviewer:''}, {fresh:false},
    {independent:null}, {complete:false}, {id:'old'}, {scope:{}}, {reason:' '},
    {reversible:'yes'}, {customMatch:null}, {customMatch:true}]) {
    const result = run({}, req => ({...response(req), ...change}), {}, change.reviewer)
    assert.equal(result.status,'blocked')
  }
  assert.equal(run({},()=>null).status,'blocked')
  assert.throws(() => run({},()=>{throw Error('unavailable')}),/unavailable/)
  const invalid = require('node:child_process').spawnSync(process.execPath,
    [require.resolve('./door-review.cjs'),'finish',require.resolve('./package.json'),'reader'],
    {input:'private error',encoding:'utf8',env:{...process.env,PATH:''}})
  assert.equal(invalid.status,1)
  assert.equal(invalid.stdout,'')
  assert.match(invalid.stderr,/Risk review blocked/)
  assert.doesNotMatch(invalid.stderr,/private error/)
})

test('new revisions, retargets, relabels and remove-restore invalidate in-flight results', () => {
  for (const after of [{head:B},{tip:H},{base:'other'},{mergeBase:H},{generation:'event-16'},
    {labels:['two-way-door']},{definitions:['send']},{pr:8},{repo:'org/other'},{scope:'harness'}]) {
    assert.equal(run({},response,after).status,'blocked')
  }
})

test('owner gates survive a valid assessment, including checks changing during review', () => {
  for (const change of [{scope:'harness'}, {scope:'mixed'},
    {draft:true}, {base:'other'}, {mergeBase:'c'.repeat(40)}, {mergeable:null},
    {protectionsVerified:false}, {reviewsSatisfied:false}, {required:null}, {auto:'yes'}]) {
    assert.equal(run({auto:true,...change}).eligible,false,JSON.stringify(change))
  }
  const checks = snapshot().checks
  for (const altered of [[], checks.slice(0,1), checks.slice(0,2), [...checks,checks[0]],
    ...[{result:'pending'},{result:'skipped'},{result:'failure'},{head:B},{tip:H},
      {trusted:false},{latest:false}].map(change => [{...checks[0],...change}, ...checks.slice(1)])]) {
    assert.equal(run({auto:true},response,{checks:altered}).eligible,false)
  }
})

test('a fresh request rejects a cached reply even when nothing changed', () => {
  let saved
  const answer = req => saved ??= response(req)
  assert.equal(run({},answer).status,'current')
  assert.equal(run({},answer).status,'blocked')
  assert.throws(() => runReview(['unknown'],snapshot),/arguments/)
})

test('incomplete input and failed reads refuse a decision', () => {
  for (const change of [{pr:0},{generation:''},{head:'short'},{labels:null},{definitions:null},
    {implementers:[]},{author:''},{tip:'?'},{mergeBase:null},{scope:null},{state:'closed'},{draft:null}]) {
    assert.throws(() => run(change),/incomplete scope/)
  }
  assert.throws(() => runReview(['start','7','worker'],()=>{throw Error('unavailable')}),/unavailable/)
})

test('contradictory reviewer output and checks for another PR never qualify', () => {
  for (const extra of [{uncertain:true},{error:'timeout'},{door:'one-way-door'}]) {
    assert.equal(run({}, req => ({...response(req),...extra})).status,'blocked')
  }
  for (const extra of [{repo:'other/project'},{pr:9},{base:'elsewhere'}]) {
    const checks = snapshot().checks.map(check => ({...check,...extra}))
    assert.equal(run({auto:true,checks}).eligible,false)
  }
})

test('review is still required for harness edits and a failed final read invalidates it', () => {
  let calls = 0
  const result = run({scope:'harness'}, req => {calls++; return response(req)})
  assert.equal(calls,1)
  assert.equal(result.status,'current')
  assert.equal(result.eligible,false)
  const ticket = runReview(['start','7','worker'],snapshot)
  assert.throws(() => runReview(['finish','ticket','reader'],()=>{throw Error('unavailable')},
    file => file === 'ticket' ? ticket : response(ticket.request)), /unavailable/)
})

test('a local reviewer can answer without seeing labels, but only for the same PR snapshot', () => {
  const { begin, complete } = require('./door-event.cjs')
  const ticket = begin(snapshot())
  assert.ok(ticket.request.id)
  assert.equal(ticket.request.scope.labels, undefined)
  const reply = response(ticket.request)
  const result = complete(ticket, reply, snapshot())
  assert.equal(result.status, 'current')
  assert.equal(result.door, 'two-way-door')
  assert.equal(result.eligible, false)
  assert.equal(complete(ticket, reply, {...snapshot(), generation:'event-16'}).status, 'blocked')
  assert.equal(complete(ticket, reply, {...snapshot(), labels:['one-way-door']}).status, 'blocked')
  assert.equal(complete(begin(snapshot()), reply, snapshot()).status, 'blocked')
})

test('a draft transition invalidates handoff even if the labels and event history are identical', () => {
  for (const draft of [true,false]) {
    const before={...snapshot(),draft}
    const ticket=runReview(['start','7','worker'],()=>before)
    assert.equal(ticket.request.scope.draft,undefined)
    assert.equal(ticket.request.draft,undefined)
    const finish=live=>runReview(['finish','ticket','reader'],()=>live,
      file=>file==='ticket'?ticket:response(ticket.request))
    assert.equal(finish(before).status,'current')
    const result=finish({...before,draft:!draft})
    assert.equal(result.status,'blocked')
    assert.equal(result.reason,'PR changed')
  }
})

test('the manual command compares the observed reviewer and live PR before accepting a label', () => {
  let live = snapshot()
  const read = (number, workers) => {
    assert.equal(number, live.pr)
    assert.deepEqual(workers, live.implementers)
    return live
  }
  const ticket = runReview(['start', '7', 'worker'], read)
  const report = response(ticket.request)
  const load = file => (file === 'ticket.json' ? ticket : report)
  const finish = id => runReview(['finish', 'ticket.json', id], read, load)
  assert.equal(finish('other').status, 'blocked')
  assert.equal(finish('reader').status, 'current')
  live = {...live, labels: ['one-way-door']}
  assert.equal(finish('reader').status, 'blocked')
  const renewed = runReview(['start', '7', 'worker'], read)
  const verdict = runReview(['finish', 'second', 'reader'], read,
    file => file === 'second' ? renewed : response(renewed.request))
  assert.equal(verdict.status, 'label-required')
  assert.equal(verdict.door, 'two-way-door')
  assert.equal(verdict.eligible, false)
})

test('handoff binds a published advisory to the labels, head and generation it saw', () => {
  const old = run({}, req => {
    assert.equal(req.scope.labels, undefined)
    return response(req)
  })
  assert.equal(old.status, 'current')
  assert.equal(old.eligible, false)
  assert.equal(old.scope.head, H)
  assert.equal(old.scope.generation, 'event-14')
  assert.deepEqual(old.labels, snapshot().labels)
})

test('PR changes invalidate a review and require fresh replies', () => {
  for (const change of [{head:'c'.repeat(40)}, {labels:['docs']},
    {labels:['docs','two-way-door','one-way-door']}, {generation:'event-16'}]) {
    let previous
    const stale = run({}, req => { previous = response(req); return previous }, change)
    assert.equal(stale.status,'blocked')
    assert.equal(stale.reason,'PR changed')
    const replay = run(change, () => previous)
    assert.equal(replay.status,'blocked')
    const fresh = run(change, response)
    assert.equal(fresh.status,change.labels ? 'label-required' : 'current')
    assert.equal(fresh.eligible,false)
    assert.equal(fresh.action,'owner')
  }
})
