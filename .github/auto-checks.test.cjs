'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {execFileSync,spawnSync} = require('node:child_process')

function project(t) {
  const cwd = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'auto-checks-'))
  t.after(()=>fs.rmSync(cwd,{recursive:true,force:true}))
  const git = (...args)=>execFileSync('git',args,{cwd,stdio:'pipe',encoding:'utf8'})
  const put = (file,text='')=>{
    const dest = path.join(cwd,file)
    fs.mkdirSync(path.dirname(dest),{recursive:true})
    fs.writeFileSync(dest,text)
  }
  const settings = (checks={},commitHook=true)=>put('.github/harness-config.json',JSON.stringify({
    version:1,commitHook,checks:{format:false,lint:false,types:false,tests:false,...checks},
    skills:{grill:false,maintain:false},protectMain:true,dependabot:false,
    reviewers:{standards:null,issue:null,bug:null,security:null}
  }))
  const run = (stage,env={})=>spawnSync(process.execPath,[require.resolve('./auto-checks.cjs'),stage],
    {cwd,encoding:'utf8',env:{...process.env,GITHUB_EVENT_NAME:'pull_request',npm_config_offline:'true',PIP_NO_INDEX:'1',...env}})
  const commit = ()=>git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','fixture')
  git('init','-q')
  put('.github/harness-paths','.github/\n.agent/\nscripts/check.py\n')
  return {cwd,git,put,settings,run,commit}
}
test('CI sees tracked sources even when the hook is disabled, commit ignores unchanged files and generated code', t=>{
  const {git,put,settings,run,commit} = project(t)
  settings({tests:true},false)
  put('client/first.mts')
  git('add','.')
  commit()
  settings({format:true})
  for (const file of ['.github/test.py','scripts/check.py','lib/vendor/x.py','dist/out.ts','node_modules/test.py','a.generated.ts','build/output.py']) put(file)
  git('add','.')
  put('src/new.py')
  for (const [stage,expected] of [['commit',/no applicable/i],['ci',/typescript.*no tests/i]]) {
    const result = run(stage)
    assert.equal(result.status,0,result.stderr)
    assert.match(result.stdout,expected)
  }
})
test('setup and commit reuse only the selected installed tool and CI also invokes tsc for .cts', t=>{
  const {put,settings,git,run,commit,cwd} = project(t)
  settings({format:true,types:true})
  put('src/value.cts','export const value=2')
  put('package.json','{"private":true}')
  put('.prettierrc.json','{"semi":false}')
  for (const [name,bin] of [['prettier','prettier'],['typescript','tsc']]) {
    put('node_modules/'+name+'/package.json',JSON.stringify({name,bin:{[bin]:'bin.cjs'},main:'index.cjs'}))
    put('node_modules/'+name+'/index.cjs','exports.getFileInfo=async()=>({ignored:false})')
    put('node_modules/'+name+'/bin.cjs',String.raw`
      require('node:fs').appendFileSync('ran.log','${name} '+JSON.stringify(process.argv.slice(2))+'\n')
      console.log('src/value.cts')
    `)
  }
  git('add','.github','src','package.json','.prettierrc.json')
  const log = path.join(cwd,'ran.log')
  for (const stage of ['doctor','setup','commit','ci']) {
    if (stage==='ci') commit()
    const result = run(stage)
    assert.equal(result.status,0,result.stderr)
    if (stage==='doctor' || stage==='setup') assert.equal(fs.existsSync(log),false)
    if (stage==='commit') {
      const output = fs.readFileSync(log,'utf8')
      assert.match(output,/prettier.*\.prettierrc\.json.*value.cts/)
      assert.doesNotMatch(output,/typescript/)
    }
    if (stage==='ci') assert.match(fs.readFileSync(log,'utf8'),/typescript.*--noEmit/)
  }
  assert.equal(fs.readFileSync(path.join(cwd,'package.json'),'utf8'),'{"private":true}')
})
test('diagnosis is read-only, failed provisioning gives recovery steps, and retry reuses a repaired install', t=>{
  const {cwd,put,settings,git,run} = project(t)
  settings({format:true})
  put('main.ts')
  git('add','.')
  const status = ()=>git('status','--porcelain')
  const before = status()
  const empty = path.join(cwd,'.git','empty')
  const env = {npm_config_cache:empty}
  const diagnosis = run('doctor',env)
  assert.equal(diagnosis.status,1)
  assert.match(diagnosis.stderr,/prettier.*setup/i)
  assert.equal(fs.existsSync(empty),false)
  const failed = run('setup',env)
  assert.equal(failed.status,1)
  assert.match(failed.stderr,/npm.*prettier.*retry/i)
  assert.equal(status(),before)
  put('node_modules/prettier/package.json','{"name":"prettier","bin":"prettier.cjs"}')
  put('node_modules/prettier/prettier.cjs','')
  const repaired = run('setup',env)
  assert.equal(repaired.status,0,repaired.stderr)
})
test('a partially staged file cannot substitute a clean working copy for the committed version', t=>{
  const {git,put,settings,run} = project(t)
  settings({lint:true})
  put('app.py','print(broken)\n')
  git('add','.')
  put('app.py','print(2)\n')
  const result = run('commit')
  assert.equal(result.status,1)
  assert.match(result.stderr,/unstaged/)
})
test('CI-only categories stay off during setup, commit and non-PR checks',t=>{
  const {put,settings,git,run,commit} = project(t)
  settings({types:true,tests:true})
  put('example.test.cts')
  git('add','.')
  for (const stage of ['setup','commit','ci']) {
    if (stage === 'ci') commit()
    const result = run(stage,{GITHUB_EVENT_NAME:''})
    assert.equal(result.status,0,result.stderr)
    assert.match(result.stdout,/no applicable/i)
  }
})
