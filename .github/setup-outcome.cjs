const { readFileSync } = require('node:fs')
const { parseStatus } = require('./setup-status.cjs')

function summary(status, agents) {
  const labels = {
    risk_assessment: 'risk assessment',
    installation: 'installation',
    first_check: status.first_check === 'pending' ? 'first Check (unconfirmed this run)' : 'first Check',
    pre_commit: 'pre-commit configuration',
    command_guardrails: 'command guardrails',
    protected_files: 'protected files',
    required_checks: 'required checks',
    dependabot: 'Dependabot',
    auto_merge: 'auto-merge'
  }
  const lines = []
  for (const group of ['verified', 'disabled', 'pending', 'unsupported']) {
    const items = Object.keys(labels).filter(key => status[key] === group)
    if (!items.length) continue
    const heading = group === 'disabled' ? 'Disabled setup management' : group[0].toUpperCase() + group.slice(1)
    lines.push(heading + ' — ' + items.map(key => labels[key]).join(', ') + '.')
  }
  const observed = []
  if (status.required_checks !== 'verified') observed.push('required checks ' + status.required_checks_observed)
  if (status.dependabot !== 'verified') {
    const state = status.dependabot_observed
    observed.push('Dependabot ' + (state === 'alerts' ? 'alerts only' : state))
  }
  if (observed.length) lines.push('Observed — ' + observed.join(', ') + '.')
  if (agents !== 'claude') {
    lines.push('Keep Codex supervised until you confirm hook trust and verify in each worktree ' +
      'that an allowed action succeeds and the hook blocks a prohibited action.')
  }
  return lines.join('\n')
}

// Schema 2 carries no mode. Check the caller's request against this run's evidence.
function outcome([mode, agents, code, extra]) {
  if (extra !== undefined || code !== '0' || !['claude', 'codex', 'both'].includes(agents)) return
  let records
  try {
    records = readFileSync(0, 'utf8')
  } catch {
    return
  }
  const status = parseStatus(records)
  if (!status) return
  if (mode === 'help') {
    const untouched = ['installation', 'first_check', 'pre_commit', 'command_guardrails',
      'protected_files', 'required_checks', 'dependabot']
    if (untouched.some(key => status[key] !== 'pending') ||
        status.required_checks_observed !== 'unknown' || status.dependabot_observed !== 'unknown') return
    return 'Help only. No installation was verified.'
  }
  if (!['new', 'rerun', 'existing'].includes(mode) || status.installation !== 'verified') return
  if (status.first_check !== (mode === 'new' ? 'verified' : 'pending')) return
  return summary(status, agents)
}

const message = outcome(process.argv.slice(2))
if (message) console.log(message)
else {
  console.error('Setup outcome could not be confirmed.')
  process.exitCode = 1
}
