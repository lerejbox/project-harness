const { lstatSync, readFileSync } = require('node:fs')

function providers(agents) {
  if (agents === 'both') return ['codex', 'claude']
  if (agents === 'codex' || agents === 'claude') return [agents]
  throw Error('Choose codex, claude or both.')
}

function parse(rows, active) {
  const choices = new Map()
  for (const row of rows) {
    const match = typeof row === 'string' && /^(codex|claude)=(session|(?!session:)[a-zA-Z0-9][\w.-]*:[a-z][a-z0-9_-]*)$/.exec(row)
    if (!match || !active.includes(match[1]) || choices.has(match[1])) {
      throw Error('Use provider=session or provider=model:effort once per selected provider.')
    }
    choices.set(match[1], match[2])
  }
  return choices
}

function read(saved, agents) {
  const active = providers(agents)
  if (typeof saved !== 'string' || !saved.endsWith('\n')) throw Error('Missing or truncated settings.')
  const choices = parse(saved.slice(0, -1).split('\n'), active)
  if ([...choices.keys()].join() !== active.join()) throw Error('Expected selected providers in codex, claude order.')
  return choices
}

function plan(agents, saved, changes, previousAgents = agents) {
  const active = providers(agents)
  const choices = saved === null ? new Map() : read(saved, previousAgents)
  for (const [provider, value] of choices) {
    if (!active.includes(provider) && value !== 'session') throw Error('Reset to session before removing a fixed reviewer.')
  }
  for (const [provider, value] of parse(changes, active)) choices.set(provider, value)
  return active.map(p => p + '=' + (choices.get(p) ?? 'session') + '\n').join('')
}

const confirm = {
  saved(planned, actual) {
    if (!planned || planned !== actual) throw Error('Saved choices differ from the plan.')
  }
}

function file(path) {
  if (!lstatSync(path).isFile()) throw Error('Expected a regular file.')
  return readFileSync(path, 'utf8')
}

function cli([action, agents, previous, path, ...changes]) {
  if (action === 'verify' && !changes.length) {
    const actual = file(previous)
    read(actual, agents)
    if (path !== undefined) confirm.saved(file(path), actual)
    return
  }
  if (action !== 'plan' || (previous === '-') !== (path === '-')) throw Error('Invalid plan arguments.')
  const saved = path === '-' ? null : file(path)
  process.stdout.write(plan(agents, saved, changes, previous))
}

if (require.main === module) {
  try {
    cli(process.argv.slice(2))
  } catch (error) {
    console.error('Reviewer settings:', error.code ? 'Cannot read file (' + error.code + ').' : error.message)
    process.exitCode = 1
  }
}

module.exports = { plan, confirm }
