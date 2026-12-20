const { execFileSync } = require('node:child_process')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { begin, complete } = require('./door-event.cjs')
const { snapshot, openPulls } = require('./door-snapshot.cjs')

// Run from the trusted base checkout. Never load the proposed branch's files.
function run(command, args, input) {
  if (command === 'bash' && process.platform === 'win32') {
    const gitCore = run('git', ['--exec-path']).trim()
    command = resolve(gitCore, '../../../bin/bash.exe')
  }
  return execFileSync(command, args, {
    input, encoding: 'utf8', stdio: 'pipe', windowsHide: true, timeout: 30000,
    maxBuffer: 16 * 1024 * 1024
  })
}

function runReview([action, target, ...ids], read, load) {
  if (action === 'start' && /^[1-9][0-9]*$/.test(target) && ids.length) {
    return begin(read(Number(target), ids))
  }
  if (!['finish','handoff'].includes(action) || !target || ids.length !== 1) throw Error('invalid arguments')
  const ticket = load(target)
  const report = load(0)
  if (!ids[0] || report?.reviewer !== ids[0]) {
    return { status: 'blocked', reason: 'reviewer mismatch', eligible: false, action: 'owner' }
  }
  const { pr, implementers } = ticket.request.scope
  const current = read(pr, implementers)
  const result = complete(ticket, report, current)
  if (action === 'handoff' && result.status === 'current') {
    const {requestMerge} = require('./dev-merge.cjs')
    result.merge = requestMerge({ticket,report},current,require('./harness-settings.cjs').load().cfg.autoMerge,run)
    if (result.merge === 'requested') result.action = 'verify'
  }
  return result
}

async function watch(run, notify, pause) {
  let previous
  do {
    const open = openPulls(run)
    const review = [], release = []
    for (const [pr, current] of open) {
      if (previous?.get(pr)?.version === current.version) continue
      if (current.release) release.push(pr)
      else review.push(pr)
    }
    if (!previous || review.length || release.length) notify(review, release)
    previous = open
  } while (await pause(previous.size))
}

async function main(argv) {
  if (argv.length === 1 && argv[0] === 'watch') {
    return watch(run, (review, release) => console.log(JSON.stringify({ review, release })),
      count => require('node:timers/promises').setTimeout(Math.max(60000, count * 3000), true))
  }
  const result = runReview(argv,
    (pr, ids) => snapshot(pr, ids, run),
    file => JSON.parse(readFileSync(file, 'utf8')))
  console.log(JSON.stringify(result))
  if (['finish','handoff'].includes(argv[0]) && result.status !== 'current') process.exitCode = 1
}

if (require.main === module) {
  main(process.argv.slice(2)).catch(() => {
    console.error('Risk review blocked. Check the open PR, local commits, GitHub access and reviewer report.')
    console.error('Verify the trusted base checkout. For handoff, check Actions access and the dev-merge workflow before retrying.')
    process.exitCode = 1
  })
}

module.exports = { runReview, watch, run }
