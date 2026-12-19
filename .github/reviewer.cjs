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

function select(saved, agents, provider, axis, explicit) {
  const value = read(saved, agents).get(provider)
  if (!value || !['Standards', 'Issue'].includes(axis)) throw Error('Unexpected provider or assignment.')
  if (explicit !== undefined) {
    const { model, effort } = explicit ?? {}
    if (provider !== 'codex' || typeof model !== 'string' || typeof effort !== 'string') {
      throw Error('Supply both model and effort in Codex.')
    }
    const pair = parse(['codex=' + model + ':' + effort], ['codex']).get(provider)
    if (value !== 'session' && value !== pair) throw Error('Conflicting reviewer settings.')
    return { model, effort }
  }
  if (value === 'session') return {}
  const [model, effort] = value.split(':')
  return { model, effort }
}

const confirm = {
  saved(planned, actual) {
    if (!planned || planned !== actual) throw Error('Saved choices differ from the plan.')
  },
  launch(saved, agents, request, session, observed) {
    const { provider, axis, id, explicit } = request
    const choice = select(saved, agents, provider, axis, explicit)
    if (typeof id !== 'string' || !id || /[\s\x00-\x1f\x7f]/.test(id) ||
        observed?.id !== id || observed.provider !== provider || observed.axis !== axis) {
      throw Error('Missing or mismatched reviewer identity.')
    }
    const { model, effort } = choice.model ? choice : session ?? {}
    let status = 'verified'
    for (const [key, expected] of Object.entries({ model, effort })) {
      const actual = observed[key]
      for (const value of [expected, actual]) {
        if (value != null && (typeof value !== 'string' || !value || value.trim() !== value)) {
          throw Error('Invalid reviewer launch evidence for ' + key + '.')
        }
      }
      if (expected == null || actual == null) {
        if (choice.model) throw Error('Missing reviewer launch evidence.')
        status = 'unverified'
      } else if (actual !== expected) {
        throw Error('Reviewer launch mismatch for ' + key + '.')
      }
    }
    return status
  }
}

function file(path) {
  if (!lstatSync(path).isFile()) throw Error('Expected a regular file.')
  return readFileSync(path, 'utf8')
}

function evidence() {
  let input
  try {
    input = JSON.parse(readFileSync(0, 'utf8'))
  } catch {
    throw Error('Expected reviewer launch evidence as JSON on stdin.')
  }
  const record = value => value !== null && typeof value === 'object' && !Array.isArray(value)
  if (!record(input) || Object.keys(input).length !== 2 || !record(input.observed) ||
      !(input.session === null || record(input.session))) {
    throw Error('Expected session and observed launch records.')
  }
  return input
}

function cli([action, agents, ...args]) {
  if (action === 'select' || action === 'launch') {
    const [path, provider, axis, ...settings] = args
    const id = action === 'launch' ? settings.shift() : undefined
    if (args.length < 3 || ![0, 2].includes(settings.length) || (action === 'launch' && !id)) {
      throw Error('Invalid reviewer arguments.')
    }
    const [model, effort] = settings
    const saved = path === '-' ? plan(agents, null, []) : file(path)
    const explicit = model === undefined ? undefined : { model, effort }
    if (action === 'select') {
      console.log(JSON.stringify(select(saved, agents, provider, axis, explicit)))
      return
    }
    const { session, observed } = evidence()
    console.log(confirm.launch(saved, agents, { provider, axis, id, explicit }, session, observed))
    return
  }
  if (action === 'verify' && args.length <= 2) {
    const [path, planned] = args
    const actual = file(path)
    read(actual, agents)
    if (planned !== undefined) confirm.saved(file(planned), actual)
    return
  }
  const [previous, path, ...changes] = args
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

module.exports = { plan, select, confirm }
