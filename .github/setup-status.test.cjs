const test = require('node:test')
const assert = require('node:assert/strict')
const { spawnSync } = require('node:child_process')

const success = `schema=2
risk_assessment=pending
installation=verified
first_check=verified
pre_commit=verified
command_guardrails=pending
protected_files=pending
required_checks=verified
dependabot=verified
auto_merge=unsupported
required_checks_observed=on
dependabot_observed=on
result=success
`
const rerun = success.replace('first_check=verified', 'first_check=pending')
const help = success.replaceAll('=verified', '=pending').replaceAll('=on', '=unknown')

function run(input, ...args) {
  const result = spawnSync(process.execPath, [__dirname + '/setup-outcome.cjs', ...args],
    { input, encoding: 'utf8' })
  assert.ifError(result.error)
  return result
}

function summary(input, mode, agents) {
  const result = run(input, mode, agents, '0')
  assert.equal(result.status, 0, result.stderr)
  assert.equal(result.stderr, '')
  return result.stdout
}

test('wizard settings distinguish disabled from pending auto-merge', () => {
  for (const state of ['pending','disabled']) {
    const text = summary(success.replace('auto_merge=unsupported','auto_merge='+state),'new','both')
    assert.match(text,new RegExp('^'+state+'.*auto-merge','im'))
  }
})

test('new setup limits verification to reported facts and keeps Codex supervised', () => {
  const text = summary(success, 'new', 'both')
  assert.match(text, /^Verified.*installation.*first Check.*pre-commit configuration.*required checks.*Dependabot/im)
  assert.match(text, /^Pending.*risk assessment.*command guardrails.*protected files/im)
  assert.match(text, /^Unsupported.*auto-merge/im)
  assert.match(text, /Codex.*supervised.*hook trust/i)
  assert.doesNotMatch(text, /https:|\/hooks/)
})

test('Codex supervision requires hook trust and both action checks in each worktree', () => {
  for (const agents of ['codex', 'both']) {
    assert.match(summary(success, 'new', agents),
      /Keep Codex supervised until you confirm hook trust and verify in each worktree that an allowed action succeeds and the hook blocks a prohibited action\./)
  }
  assert.doesNotMatch(summary(success, 'new', 'claude'), /Codex/)
})

test('rerun and existing distinguish disabled management from observed settings', () => {
  const disabled = rerun.replaceAll('=verified', '=disabled').replace('installation=disabled', 'installation=verified')
    .replace('required_checks_observed=on', 'required_checks_observed=unknown')
  for (const [state, label] of Object.entries({ on: 'on', alerts: 'alerts only', off: 'off', unknown: 'unknown' })) {
    const text = summary(disabled.replace('dependabot_observed=on', 'dependabot_observed=' + state),
      state === 'on' ? 'existing' : 'rerun', 'claude')
    assert.match(text, /^Disabled.*management.*pre-commit.*required checks.*Dependabot/im)
    assert.match(text, new RegExp('Observed.*required checks unknown.*Dependabot ' + label, 'i'))
    assert.match(text, /^Pending.*first Check.*this run/im)
    assert.doesNotMatch(text, /Codex|^Verified.*(Check|Dependabot|pre-commit)/im)
  }
})

test('unsupported controls stay out of pending and verified groups', () => {
  const text = summary(rerun.replace(/(command_guardrails|protected_files)=pending/g, '$1=unsupported')
    .replace('pre_commit=verified', 'pre_commit=unsupported'), 'rerun', 'codex')
  assert.match(text, /^Unsupported.*pre-commit.*command guardrails.*protected files.*auto-merge/im)
  assert.match(text, /Codex.*supervised/i)
})

test('help confirms no installation', () => {
  assert.equal(summary(help, 'help', 'claude'), 'Help only. No installation was verified.\n')
})

function reject(input, args = ['new', 'both', '0']) {
  const result = run(input, ...args)
  assert.equal(result.status, 1)
  assert.equal(result.stdout, '')
  assert.equal(result.stderr, 'Setup outcome could not be confirmed.\n')
}

test('mode, agent selection and process status must agree with a successful report', () => {
  for (const mode of ['new', 'existing', 'rerun']) reject(help, [mode, 'both', '0'])
  for (const mode of ['help', 'existing', 'rerun', 'PRIVATE']) reject(success, [mode, 'both', '0'])
  reject(rerun)
  reject(success, ['new', 'PRIVATE', '0'])
  for (const code of ['1', '', '00', 'PRIVATE']) reject(success, ['new', 'both', code])
  reject(success, ['new', 'both'])
  reject(success, ['new', 'both', '0', 'PRIVATE'])
  reject(success.replace('success', 'failed'))
})

test('incomplete, duplicate, malformed or conflicting records give only a fixed error', () => {
  for (const input of ['', success.slice(0, -1), success.replaceAll('\n', '\r\n'), success + '\n',
    success.replace('schema=2', 'schema=1'), success.replace('risk_assessment=pending\n', ''),
    success.replace('pre_commit=verified', 'pre_commit=disabled\npre_commit=verified'),
    success.replace('result=', 'PRIVATE=on\nresult='), success.replace('pending', 'PRIVATE'),
    success.replace('required_checks_observed=on', 'required_checks_observed=unknown'),
    success.replace('dependabot_observed=on', 'dependabot_observed=alerts'),
    success.replace('result=success\n', '').replace('installation=', 'result=success\ninstallation=')
  ]) reject(input)
})
