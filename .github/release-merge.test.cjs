const test = require('node:test')
const assert = require('node:assert/strict')
const {promote} = require('./release-merge.cjs')
function scenario(change = () => {}) {
  const head='a'.repeat(40), base='b'.repeat(40), repo='example/app'
  const input={repo,base,pr:'12',head,version:'v1.1.0'}
  const branch=(ref,sha)=>({repo:{full_name:repo},ref,sha})
  const pull={head:branch('dev',head),base:branch('main',base),state:'open',draft:false,
    mergeable:true,mergeable_state:'clean',title:'Release v1.1.0',
    body:'## Summary\nNew feature\n\n## Source\n'+head}
  const runs=['Check','Harness'].map((name,i)=>({id:i+1,head_sha:head,
    path:'.github/workflows/'+name.toLowerCase()+'.yml',event:i?'pull_request_target':'pull_request',
    status:'completed',conclusion:'success',pull_requests:[{number:12,head:pull.head,base:pull.base}]}))
  const checks=['Check','Harness'].map((name,i)=>({name,state:'SUCCESS',
    link:'https://github.com/example/app/actions/runs/'+(i+1)+'/job/23'}))
  checks.push({name:'GitGuardian',state:'SUCCESS'})
  const state={input,pull,runs,checks,rules:[{type:'deletion'}],writes:[]}
  change(state)
  let reads=0
  function request(args) {
    const route=args[1]
    if (args[0]==='pr') return checks
    if (route==='repos/example/app') return {allow_merge_commit:true,delete_branch_on_merge:true}
    if (route.endsWith('/rules/branches/dev')) return state.rules
    if (route.includes('/actions/runs?')) return [{workflow_runs:runs}]
    if (route.endsWith('/pulls/12')) return ++reads===2 && state.moved ? {...pull,state:'closed'} : pull
    if (route.endsWith('/pulls/12/merge')) {
      state.writes.push(args)
      return {merged:true,sha:'c'.repeat(40)}
    }
    throw Error('Unexpected API route '+route)
  }
  return {...state,run:()=>promote(input,request)}
}
test('installed release dispatch pins the approved merge with development auto-merge on or off',t=>{
  const fs=require('node:fs')
  const path=require('node:path')
  const cwd=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'release-'))
  t.after(()=>fs.rmSync(cwd,{recursive:true,force:true}))
  fs.mkdirSync(path.join(cwd,'.github'))
  const {input:{repo,base,head,pr,version},pull,runs,checks}=scenario()
  const event=path.join(cwd,'event.json')
  fs.writeFileSync(event,JSON.stringify({inputs:{head,pr,version}}))
  const stub=path.join(cwd,'gh.cjs')
  fs.writeFileSync(stub,`
    const {pull,runs,checks}=${JSON.stringify({pull,runs,checks})}
    require('node:child_process').execFileSync=(cmd,args)=>{
      if (cmd!=='gh') throw Error(cmd)
      if (args[0]==='pr') return JSON.stringify(checks)
      if (args[1]==='repos/example/app') return JSON.stringify({allow_merge_commit:true,delete_branch_on_merge:false})
      if (args[1].includes('/actions/runs?')) return JSON.stringify([{workflow_runs:runs}])
      if (args[1].endsWith('/pulls/12')) return JSON.stringify(pull)
      require('node:fs').appendFileSync('writes',JSON.stringify(args))
      return JSON.stringify({merged:true,sha:'c'.repeat(40)})
    }
  `)
  for (const autoMerge of [false,true]) {
    const cfg={...require('./harness-settings.cjs').defaults('available'),autoMerge}
    fs.writeFileSync(path.join(cwd,'.github/harness-config.json'),JSON.stringify(cfg))
    fs.writeFileSync(path.join(cwd,'writes'),'')
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',stub,require.resolve('./release-merge.cjs')],{cwd,encoding:'utf8',env:{
        GITHUB_EVENT_NAME:'workflow_dispatch',GITHUB_EVENT_PATH:event,GITHUB_REF:'refs/heads/main',
        GITHUB_REPOSITORY:repo,GITHUB_SHA:base}})
    assert.equal(result.status,0,result.stderr)
    assert.deepEqual(JSON.parse(fs.readFileSync(path.join(cwd,'writes'))),
      ['api','repos/example/app/pulls/12/merge','--method','PUT','-f','sha='+head,'-f','merge_method=merge'])
  }
})

test('prerelease dispatch fails before the first request',()=>{
  const {input}=scenario()
  input.version='v1.2.3-rc.1'
  const requests=[]
  assert.throws(()=>promote(input,args=>requests.push(args)),/Invalid release inputs/)
  assert.deepEqual(requests,[])
})

test('release notes can include subsections before engineering references',()=>{
  const s=scenario()
  s.pull.body=s.pull.body.replace('New feature','### Bug fixes\nExports keep filters.\n\n## Engineering\n#180')
  assert.equal(s.run(),'c'.repeat(40))
})

test('one pinned promotion after integrated checks including an external check',()=>{
  const s=scenario()
  s.input.version='v1.2.3'
  s.pull.title='Release v1.2.3'
  assert.equal(s.run(),'c'.repeat(40))
  assert.deepEqual(s.writes,[['api','repos/example/app/pulls/12/merge','--method','PUT',
    '-f','sha='+'a'.repeat(40),'-f','merge_method=merge']])
})
for (const [reason,change] of Object.entries({
  moved:s=>s.moved=true, fork:s=>s.pull.head.repo.full_name='fork/app',
  changed:s=>s.pull.head.sha='d'.repeat(40),retarget:s=>s.pull.base.ref='dev',
  stale:s=>s.runs[0].pull_requests[0].base={ref:'main',sha:'d'.repeat(40)},
  pending:s=>s.checks[2].state='PENDING', failed:s=>s.runs[0].conclusion='failure',
  missing:s=>s.runs.pop(),unprotected:s=>s.rules=[],version:s=>s.input.version='v1.2.0',
  unlinked:s=>s.runs.push({...failedBuild(s),pull_requests:[]}),
  emptySummary:s=>s.pull.body=s.pull.body.replace('New feature','## Engineering\n#180'),
  notes:s=>s.pull.body='',blocked:s=>s.pull.mergeable_state='blocked',
  rerun:s=>s.runs.push({...s.runs[0],id:4,status:'in_progress'})
})) test('no merge when '+reason,()=>{
  const s=scenario(change)
  assert.throws(s.run)
  assert.deepEqual(s.writes,[])
})
test('an unlinked success cannot clear a failure on the release PR',()=>{
  const s=scenario(s=>s.runs.push(failedBuild(s),
    {...failedBuild(s),id:4,conclusion:'success',pull_requests:[]}))
  assert.throws(s.run,/Workflow failed to start/)
  assert.deepEqual(s.writes,[])
})
function failedBuild(s) {
  return {...s.runs[0],path:'.github/workflows/build.yml',id:3,conclusion:'startup_failure'}
}
test('a startup failure without a job blocks promotion even after checks passed',()=>{
  const s=scenario(s=>s.runs.push(failedBuild(s)))
  assert.throws(s.run,/Workflow failed to start/)
  assert.deepEqual(s.writes,[])
})
for (const [reason,change] of Object.entries({
  recovered:s=>s.runs.unshift({...failedBuild(s),id:4,conclusion:'success'},failedBuild(s)),
  otherPR:s=>s.runs.push({...failedBuild(s),pull_requests:[{number:13}]}),
  otherHead:s=>s.runs.push({...failedBuild(s),head_sha:'d'.repeat(40)})
})) test('allow promotion with startup failure for '+reason,()=>{
  const s=scenario(change)
  assert.equal(s.run(),'c'.repeat(40))
})
