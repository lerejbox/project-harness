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
  if (action !== 'finish' || !target || ids.length !== 1) throw Error('invalid arguments')
  const ticket = load(target)
  const report = load(0)
  if (!ids[0] || report?.reviewer !== ids[0]) {
    return { status: 'blocked', reason: 'reviewer mismatch', eligible: false, action: 'owner' }
  }
  const { pr, implementers } = ticket.request.scope
  return complete(ticket, report, read(pr, implementers))
}

async function watch(run, notify, pause) {
  let previous
  do {
    const open = openPulls(run)
    const changed = [...open.keys()].filter(pr => previous?.get(pr) !== open.get(pr))
    if (!previous || changed.length) notify(changed)
    previous = open
  } while (await pause(previous.size))
}

async function main(argv) {
  if (argv.length === 1 && argv[0] === 'watch') {
    return watch(run, review => console.log(JSON.stringify({ review })),
      count => require('node:timers/promises').setTimeout(Math.max(60000, count * 3000), true))
  }
  const result = runReview(argv,
    (pr, ids) => snapshot(pr, ids, run),
    file => JSON.parse(readFileSync(file, 'utf8')))
  console.log(JSON.stringify(result))
  if (argv[0] === 'finish' && result.status !== 'current') process.exitCode = 1
}

if (require.main === module) {
  main(process.argv.slice(2)).catch(() => {
    console.error('Risk review blocked. Check the open PR, local commits, GitHub access and reviewer report.')
    console.error('Use watch, start PR WORKER... or finish TICKET REVIEWER < report.json from the trusted base checkout.')
    process.exitCode = 1
  })
}

module.exports = { runReview, watch }
