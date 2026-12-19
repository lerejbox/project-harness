'use strict'

const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { spawnSync } = require('node:child_process')
const cli = path.join(__dirname, 'harness.cjs')
const file = '.github/harness-config.json'

function project(t) {
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'harness settings '))
  t.after(() => fs.rmSync(cwd, {recursive:true, force:true}))
  const run = (args, input='', env={}) => spawnSync(process.execPath,
    [cli, ...args.split(' ').filter(Boolean)],
    {cwd, input, env:{...process.env, ...env}, encoding:'utf8', timeout:10000})
  return {cwd, run}
}

test('local command lists actions and guides users outside a project', t => {
  const {run} = project(t)
  for (const alias of ['', '-h', 'help', '--help']) {
    const {status,stderr} = run(alias)
    assert.equal(status, 0, stderr)
    for (const command of ['setup','config','config show','config reviewers','doctor']) {
      assert.ok(stderr.includes('harness '+command))
    }
    assert.match(stderr, /node .github\/harness.cjs/)
    assert.doesNotMatch(stderr, /harness help|--installed|preview/i)
  }
  const outside = run('config')
  assert.notEqual(outside.status, 0)
  assert.match(outside.stderr, /project root/)
})

const setup = {HARNESS_REPOSITORY:'owner/app',HARNESS_VISIBILITY:'Private', HARNESS_PROTECTION:'available'}
test('setup emits only approved defaults to installer after confirmation', t => {
  const {run} = project(t)
  for (const input of ['', 'no\n']) {
    const aborted = run('setup', input, setup)
    assert.equal(aborted.status,130)
    assert.equal(aborted.stdout,'')
  }
  const result = run('setup','\n',setup)
  assert.equal(result.status,0,result.stderr)
  assert.deepEqual(JSON.parse(result.stdout),{
    version:1, skills:{grill:false,maintain:false}, checks:{format:true,lint:true,types:true,tests:true},
    commitHook:true, protectMain:true, dependabot:false,
    reviewers:{standards:null,issue:null,bug:null,security:null}
  })
  assert.match(result.stderr,/owner\/app.*Private.*main/)
  assert.match(result.stderr,/Continue to install/)
  assert.doesNotMatch(result.stderr,/Cancel|Back/)
  const blocked = run('setup','yes\n',{...setup,HARNESS_PROTECTION:'permission'})
  assert.match(blocked.stderr,/admin/)
  assert.equal(JSON.parse(blocked.stdout).protectMain,false)
})

function installed(t) {
  const p = project(t)
  const settings = path.join(p.cwd,file)
  fs.mkdirSync(path.dirname(settings))
  for (const provider of ['.agents','.claude']) {
    for (const skill of ['grill','maintain']) {
      const dir = path.join(p.cwd,provider,'skills',skill)
      fs.mkdirSync(dir,{recursive:true})
      fs.writeFileSync(path.join(dir,'SKILL.md'),'local '+provider)
    }
  }
  fs.writeFileSync(settings, p.run('setup','1\n2\n\n',setup).stdout)
  return {...p, settings, read:()=>JSON.parse(fs.readFileSync(settings))}
}

test('changes need confirmation and optional skill edits survive both transitions', t => {
  const {cwd,read,settings,run} = installed(t)
  const original = fs.readFileSync(settings,'utf8')
  const canceled = run('config','1\n\nno\n')
  assert.match(canceled.stderr,/Pending changes.*grill/s)
  assert.equal(fs.readFileSync(settings,'utf8'),original)
  for (const enabled of [false,true]) {
    const saved = run('config','1\n\nyes\n')
    assert.equal(saved.status,0,saved.stderr)
    assert.deepEqual(read().skills,{grill:enabled,maintain:true})
    for (const provider of ['.agents','.claude']) {
      const skill = name=>path.join(cwd,provider,'skills',name,'SKILL.md')
      assert.equal(fs.existsSync(skill('grill')),enabled)
      if (enabled) assert.equal(fs.readFileSync(skill('grill'),'utf8'),'local '+provider)
      assert.ok(fs.existsSync(skill('maintain')))
    }
  }
})

function fakeCodex(cwd) {
  const bin = path.join(cwd,'bin')
  fs.mkdirSync(bin)
  fs.writeFileSync(path.join(bin,'codex'),'#!/bin/sh\n[ "$1" = --version ] && echo codex-cli 0.180.0\n',{mode:0o755})
  fs.writeFileSync(path.join(cwd,'models_cache.json'),JSON.stringify({models:[
    {slug:'gpt-example',visibility:'list',supported_reasoning_levels:[{effort:'low'},{effort:'high'}]},
    {slug:'hidden',visibility:'hide',supported_reasoning_levels:[{effort:'high'}]}
  ]}))
  const git = spawnSync('git',['--exec-path'],{encoding:'utf8'}).stdout.trim()
  return {CODEX_HOME:cwd, PATH:process.platform === 'win32' ?
    bin+';'+path.resolve(git,'../../../cmd') : bin}
}

test('configure two roles, reload and reset without changing the others', t => {
  const {cwd,run,read} = installed(t)
  const env = fakeCodex(cwd)
  const result = run('config reviewers','2\n4\n\n2\n\n2\n\nyes\n',env)
  assert.equal(result.status,0,result.stderr)
  assert.doesNotMatch(result.stderr,/hidden|Claude Code/)
  assert.match(result.stderr,/unverified/i)
  const choice = {provider:'codex',model:'gpt-example',effort:'high'}
  assert.deepEqual(read().reviewers,{standards:choice,issue:null,bug:choice,security:null})
  assert.match(run('config show').stderr,/standards.*gpt-example.*high.*issue.*Inherit session/s)
  const reset = run('config reviewers','2\n3\n4\n\n\n\nyes\n',env)
  assert.equal(reset.status,0,reset.stderr)
  assert.deepEqual(read().reviewers,{standards:null,issue:null,bug:choice,security:null})
})

test('menu opens setup only on request and offers Back before installation', t => {
  const {run} = project(t)
  const result = run('','\n12\n\n1\n\n',setup)
  assert.equal(result.status,0,result.stderr)
  assert.match(result.stderr,/harness setup.*Continue to install.*Back to commands.*harness setup/s)
  assert.equal(JSON.parse(result.stdout).skills.grill,true)
})

test('doctor reports missing features and sign-in without echoing secrets or repairing', t => {
  const {cwd,run,settings,read} = installed(t)
  const env = fakeCodex(cwd)
  fs.appendFileSync(path.join(cwd,'bin','codex'),'echo SECRET >&2; exit 1\n')
  const cfg = read()
  cfg.reviewers.issue = {provider:'claude',model:'haiku',effort:null}
  fs.writeFileSync(settings,JSON.stringify(cfg))
  const result = run('doctor','',env)
  assert.notEqual(result.status,0)
  assert.match(result.stderr,/push guard/i)
  assert.match(result.stderr,/Claude Code.*missing/i)
  assert.match(result.stderr,/unverified/i)
  assert.doesNotMatch(result.stderr,/SECRET/)
  assert.equal(fs.readFileSync(settings,'utf8'),JSON.stringify(cfg))
  assert.equal(fs.existsSync(path.join(cwd,'.githooks')),false)
})

test('an interrupted edit cannot replace newer settings or relocate skills', {timeout:5000}, async t => {
  const {cwd,settings} = installed(t)
  const child = require('node:child_process').spawn(process.execPath,[cli,'config'],{cwd})
  t.after(()=>child.kill())
  let output = ''
  const changed = '{"newer":true}'
  child.stderr.on('data',chunk=>{
    output += chunk
    if (output.includes('Pending changes') && !child.stdin.writableEnded) {
      fs.writeFileSync(settings,changed)
      child.stdin.end('yes\n')
    }
  })
  child.stdin.write('1\n\n')
  const [code] = await require('node:events').once(child,'close')
  assert.notEqual(code,0)
  assert.match(output,/changed.*retry/i)
  assert.equal(fs.readFileSync(settings,'utf8'),changed)
  assert.ok(fs.existsSync(path.join(cwd,'.agents/skills/grill/SKILL.md')))
})

test('switching on local formatting provisions tools and surfaces failures after save', t => {
  const {cwd,run,settings,read} = installed(t)
  const cfg = read()
  cfg.checks.format = false
  fs.writeFileSync(settings,JSON.stringify(cfg))
  fs.writeFileSync(path.join(cwd,'.github/auto-checks.cjs'),
    "if (process.argv[2] === 'setup') process.exit(1)")
  const result = run('config','6\n\nyes\n')
  assert.notEqual(result.status,0)
  assert.match(result.stderr,/saved.*auto-checks.cjs setup/s)
  assert.equal(read().checks.format,true)
})
