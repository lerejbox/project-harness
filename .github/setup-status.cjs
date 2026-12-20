const fields = {
  schema: ['2'],
  risk_assessment: ['pending'],
  installation: ['pending', 'verified'],
  first_check: ['pending', 'verified'],
  pre_commit: ['pending', 'verified', 'disabled', 'unsupported'],
  command_guardrails: ['pending', 'unsupported'],
  protected_files: ['pending', 'unsupported'],
  required_checks: ['pending', 'verified', 'disabled'],
  dependabot: ['pending', 'verified', 'disabled'],
  auto_merge: ['unsupported', 'pending', 'disabled'],
  required_checks_observed: ['on', 'unknown'],
  dependabot_observed: ['on', 'alerts', 'off', 'unknown'],
  result: ['success', 'failed']
}

// Only return evidence from a single complete, successful report.
function parseStatus(records) {
  if (!records.startsWith('schema=2\n') || !records.endsWith('result=success\n')) return null
  const evidence = {}
  for (const row of records.slice(0, -1).split('\n')) {
    const [key, value, extra] = row.split('=')
    if (extra !== undefined || !Object.hasOwn(fields, key) || Object.hasOwn(evidence, key) ||
        !fields[key].includes(value)) return null
    evidence[key] = value
  }
  if (Object.keys(evidence).length !== Object.keys(fields).length) return null
  for (const key of ['required_checks', 'dependabot']) {
    if (evidence[key] === 'verified' && evidence[key + '_observed'] !== 'on') return null
  }
  return evidence
}

module.exports = { parseStatus }
