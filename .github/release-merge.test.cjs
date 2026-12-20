const test = require('node:test')
const assert = require('node:assert/strict')
const {promote} = require('./release-merge.cjs')
function scenario(change = () => {}) {
  const head='a'.repeat(40), base='b'.repeat(40), repo='example/app'
  const input={repo,base,pr:'12',head,version:'v1.1.0',enabled:true}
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
test('one pinned promotion after integrated checks including an external check',()=>{
  const s=scenario()
  assert.equal(s.run(),'c'.repeat(40))
  assert.deepEqual(s.writes,[['api','repos/example/app/pulls/12/merge','--method','PUT',
    '-f','sha='+'a'.repeat(40),'-f','merge_method=merge']])
})
for (const [reason,change] of Object.entries({
  disabled:s=>s.input.enabled=false, moved:s=>s.moved=true, fork:s=>s.pull.head.repo.full_name='fork/app',
  changed:s=>s.pull.head.sha='d'.repeat(40),retarget:s=>s.pull.base.ref='dev',
  stale:s=>s.runs[0].pull_requests[0].base={ref:'main',sha:'d'.repeat(40)},
  pending:s=>s.checks[2].state='PENDING', failed:s=>s.runs[0].conclusion='failure',
  missing:s=>s.runs.pop(),unprotected:s=>s.rules=[],version:s=>s.input.version='v1.2.0',
  unlinked:s=>s.runs.push({...failedBuild(s),pull_requests:[]}),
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
