'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const {spawnSync} = require('node:child_process')
const file = require('node:path').join(__dirname, 'setup-wizard.cjs')

function choose(input, args = ['new','v9.8.7','field-notes','','main']) {
  return spawnSync(process.execPath, [file, ...args], {
    input: input.join('\n') + '\n', encoding: 'utf8', timeout: 5000
  })
}

function terminalAnswer(term, input) {
  // Give readline terminal input through a pipe so the test works in CI.
  const tty = `
    process.stdin.isTTY = process.stderr.isTTY = true
    process.stdin.setRawMode = raw => {
      if (raw && process.env.TERM === 'dumb') throw Error('No raw line editing')
    }
    process.stderr.columns = 80
    require(process.argv[1])
  `
  return spawnSync(process.execPath, ['-e', tty, file, 'new', 'v9.8.7', 'notes', '', 'main'], {
    input, encoding: 'utf8', timeout: 5000,
    env: {...process.env, TERM: term, NO_COLOR: '1'}
  })
}

test('a basic terminal can send edited lines and cancel without raw input', () => {
  const r = terminalAnswer('dumb', 'Notes\n/quit\n')
  assert.equal(r.status, 2, r.stderr)
  assert.match(r.stderr, /What does it do\?/)
  assert.equal(r.stdout, '')
})

test('editing a terminal answer keeps the question on the line', () => {
  const r = terminalAnswer('xterm', 'Notess\x7f\r/quit\r')
  assert.equal(r.status, 2, r.stderr)
  assert.match(r.stderr, /Name \[notes\]  > Notes(?!s)/)
  assert.equal(r.stdout, '')
})

test('one approval produces an explicit, editable plan for a new project', () => {
  const r = choose(['', 'Keep field notes.', '2', '', '4', '', '3', '2', 'yes'])
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stderr, /Optional skills[\s\S]*Review your choices[\s\S]*retro/)
  assert.match(r.stderr, /v9.8.7/)
  assert.match(r.stderr, /one commit[\s\S]*Check/)
  assert.match(r.stdout, /^agents=codex$/m)
  assert.match(r.stdout, /^skills=retro$/m)
  assert.match(r.stdout, /^name=field-notes$/m)
  assert.match(r.stdout, /^description=Keep field notes\.$/m)
  assert.match(r.stdout, /^reviewer_codex=session$/m)
  const policy = JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1])
  assert.deepEqual(policy.languages, [])
  assert.deepEqual(policy.boundaries ?? [], [])
  assert.equal(policy.commit, false)
})

test('the three optional skills can each be selected independently', () => {
  for (const [answer, expected] of [
    ['', 'none'], ['1', 'grill'], ['2', 'retro'], ['3', 'maintain'],
    ['1 2', 'grill,retro'], ['1 3', 'grill,maintain'], ['2 3', 'retro,maintain'],
    ['all', 'grill,retro,maintain']
  ]) {
    const r = choose(['', 'Keep notes.', '3', answer, '4', '', 'yes'])
    assert.equal(r.status, 0, r.stderr)
    assert.deepEqual(r.stdout.match(/^skills=.*$/gm), ['skills=' + expected])
  }
})

test('Decide later installs nothing and CI flags newly committed Python or TypeScript', t => {
  const fs = require('node:fs')
  const path = require('node:path')
  const {execFileSync} = require('node:child_process')
  const {provision} = require('./provision.cjs')
  const {check} = require('./tooling.cjs')
  const r = choose(['', 'Keep notes.', '1', '', '', '', 'yes'])
  assert.equal(r.status, 0, r.stderr)
  const policy = JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1])
  for (const [file, language] of [['app.py', 'python'], ['app.ts', 'typescript']]) {
    const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'later-'))
    t.after(() => fs.rmSync(dir, {recursive: true, force: true}))
    const git = (...args) => execFileSync('git', args, {cwd: dir, stdio: 'pipe'})
    git('init', '-q')
    fs.mkdirSync(path.join(dir, '.github'))
    fs.writeFileSync(path.join(dir, '.github/harness-paths'), '.github/\n')
    provision(dir, 'notes', policy, assert.fail)
    const commit = () => {
      git('add', '.')
      git('-c', 'user.name=test', '-c', 'user.email=test@example.org', 'commit', '-qm', 'fixture')
    }
    commit()
    assert.deepEqual(check(dir, 'ci', assert.fail), [])
    fs.writeFileSync(path.join(dir, file), '')
    commit()
    assert.throws(() => check(dir, 'ci', assert.fail), new RegExp('Configure ' + language + ' for format, lint, types, tests'))
  }
  assert.match(r.stderr, /Review your choices[\s\S]*CI will fail.*Python or TypeScript/)
  assert.doesNotMatch(r.stderr, /download the selected tools/)
})

test('turning off language tools is explicit and stays off on a rerun', () => {
  const off = {languages: [], features: {format: false, lint: false, types: false, tests: false},
    commit: false, boundaries: []}
  const saved = ['reconfigure', 'v9.8.7', 'Notes', 'Keep notes.', 'main', 'codex', 'none',
    'yes', 'yes', 'no', 'none', JSON.stringify(off), '', 'session']
  for (const r of [choose(['', 'Keep notes.', '2', '', '5', '', 'yes']), choose(['4', '', 'yes'], saved)]) {
    assert.equal(r.status, 0, r.stderr)
    assert.deepEqual(JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1]), off)
    assert.match(r.stderr, /Review your choices[\s\S]*Language +Off/)
    assert.doesNotMatch(r.stderr, /Review your choices[\s\S]*(CI will fail|download the selected tools)/)
  }
})

test('owners see what protections do before confirming new or saved choices', () => {
  const saved = ['reconfigure', 'v9.8.7', 'Notes', 'Keep notes.', 'main', 'codex', 'none',
    'yes', 'yes', 'no', 'none', JSON.stringify({languages: [], features: {}, commit: false}), '', 'session']
  for (const r of [choose(['', 'Keep notes.', '2', '', '4', '', 'no']), choose(['no'], saved)]) {
    assert.equal(r.status, 2, r.stderr)
    assert.equal(r.stdout, '')
    const prompt = r.stderr.search(/yes to (install|apply)/)
    assert.ok(prompt > 0, r.stderr)
    const before = r.stderr.slice(0, prompt)
    assert.match(before, /block force pushes and deletion of main/i)
    assert.match(before, /public repositories.*Actions.*harness\.yml.*only.*pull_request_target/i)
    assert.match(before, /agent hooks.*block.*commands.*edits to protected files/i)
    assert.match(before, /owner.*trust.*enforcement/i)
    assert.match(before, /supervise Codex/i)
  }
})

test('Advanced picks boundaries by language and reviewers by agent', () => {
  const r = choose(['', 'Read documents.', '3', '1,3', '3', '2 4', '1 2', 'a',
    '2', 'yes', '', 'model-one:high', 'Publish an invoice', 'yes'])
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stderr, /Advanced[\s\S]*TypeScript[\s\S]*model-one:high/)
  assert.match(r.stdout, /^skills=grill,maintain$/m)
  assert.match(r.stdout, /^reviewer_claude=session$/m)
  assert.match(r.stdout, /^reviewer_codex=model-one:high$/m)
  assert.match(r.stdout, /^one_way_doors=Publish an invoice$/m)
  const p = JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1])
  assert.deepEqual(p.languages, ['python', 'typescript'])
  assert.deepEqual(p.features, {format: false, lint: true, types: false, tests: true})
  assert.deepEqual(p.boundaries, ['typescript'])
  assert.equal(p.commit, true)
})

test('decline, EOF and /quit return no plan and no partial approval', () => {
  for (const input of [[''], ['City', '/quit'], ['','Read documents.','1','','4','','']]) {
    const r = choose(input)
    assert.equal(r.status, 2, r.stderr)
    assert.equal(r.stdout, '')
    assert.match(r.stderr, /Cancelled/)
  }
})

test('edit saved choices without starting a second install', () => {
  const args = ['reconfigure', 'v9.8.7', 'Notes', 'Keep notes.', 'main', 'both', 'retro', 'no', 'yes', 'no', 'Publish emails',
    JSON.stringify({languages:['python'], features:{format:false, lint:true, types:false, tests:false}, commit:false}), 'session', 'code:medium']
  const r = choose(['1','Notes Pro','','yes'], args)
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stderr, /Review your choices[\s\S]*Notes Pro/)
  assert.doesNotMatch(r.stderr, /empty clone|push one commit/)
  assert.match(r.stdout, /^skills=retro$/m)
  assert.match(r.stdout, /^reviewer_codex=code:medium$/m)
  assert.match(r.stdout, /^pre_commit=no$/m)
  assert.match(r.stdout, /^one_way_doors=Publish emails$/m)
  assert.match(r.stdout, /^description=Keep notes\.$/m)
  assert.equal(JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1]).features.lint,true)
})

test('a second clone can decline saved pre-commit checks before activating them', () => {
  const args = ['reconfigure', 'v9.8.7', 'Notes', 'Keep notes.', 'main', 'codex',
    'none', 'yes', 'no', 'no', 'none',
    JSON.stringify({languages: ['python'], features: {format: true, lint: false, types: false, tests: false}, commit: true}),
    '', 'session', 'no']
  const r = choose(['5', 'none', 'yes'], args)
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout, /^pre_commit=no$/m)
  assert.equal(JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1]).commit, false)
})

test('reruns keep installed skills and an active hook when GitHub protections are cleared', () => {
  const args = ['reconfigure', 'v9.8.7', 'Notes', 'Keep notes.', 'main', 'codex',
    'maintain,retro', 'yes', 'yes', 'yes', 'none',
    JSON.stringify({languages: ['python'], features: {format: true, lint: false, types: false, tests: false}, commit: true}),
    '', 'session']
  const r = choose(['3', '5', 'none', 'yes'], args)
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout, /^pre_commit=yes$/m)
  assert.match(r.stdout, /^required_checks=no$/m)
  assert.match(r.stdout, /^dependabot=no$/m)
  assert.match(r.stdout, /^skills=maintain,retro$/m)
  assert.equal(JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1]).commit, true)
  assert.doesNotMatch(r.stderr, /\[.\] Pre-commit|Optional skills|1–5/)
  assert.match(r.stderr, /core\.hooksPath/)
  assert.match(r.stderr, /Review skill changes separately/)
})

test('choosing a language after Decide later offers the same defaults as first selection', () => {
  const start = ['', 'Keep notes.', '1', '']
  const direct = choose([...start, '1', '', '', 'yes'])
  const edited = choose([...start, '', '', '4', '1', '', 'yes'])
  assert.equal(direct.status, 0, direct.stderr)
  assert.equal(edited.status, 0, edited.stderr)
  assert.equal(edited.stdout, direct.stdout)
  assert.deepEqual(JSON.parse(edited.stdout.match(/^requested_policy=(.*)$/m)[1]), {
    languages: ['python'], features: {format: true, lint: true, types: true, tests: true},
    commit: false, boundaries: []
  })
  assert.match(edited.stdout, /^skills=none$/m)
  assert.match(edited.stdout, /^reviewer_claude=session$/m)
})

test('invalid answers retry only the current prompt and never imply approval', () => {
  const start = ['', 'Keep notes.', '9', '2', '0', '', '', '', 'yes please']
  for (const end of [[], [''], ['no', 'yes'], ['/quit', 'yes']]) {
    const r = choose([...start, ...end])
    assert.equal(r.status, 2, r.stderr)
    assert.equal(r.stdout, '')
    assert.match(r.stderr, /Choose one of the numbers/)
    assert.match(r.stderr, /Enter numbers separated/)
    assert.equal(r.stderr.match(/Review your choices/g).length, 1)
  }
  const confirmed = choose([...start, 'yes'])
  assert.equal(confirmed.status, 0, confirmed.stderr)
  assert.equal(confirmed.stdout.match(/^agents=codex$/gm).length, 1)
})

test('invalid launch arguments cannot produce an install plan or extra output lines', () => {
  for (const args of [
    ['unknown', 'v9.8.7', 'Notes', 'Keep notes.', 'main'],
    ['new', 'v9.8.7', 'Notes', 'Keep notes.\nextra=value', 'main'],
    ['new', 'v9.8.7', 'Notes', 'Keep notes.']
  ]) {
    const r = choose(['', '', '1', '', '', '', 'yes'], args)
    assert.equal(r.status, 1, r.stderr)
    assert.equal(r.stdout, '')
    assert.doesNotMatch(r.stderr, /extra=value|Review your choices/)
  }
})
