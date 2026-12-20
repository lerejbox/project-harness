'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const {begin} = require('./door-event.cjs')
const {requestMerge, merge} = require('./dev-merge.cjs')

const repo = 'org/app', head = 'a'.repeat(40), tip = 'b'.repeat(40)
const current = {repo,pr:3,author:'dev1',implementers:['worker'],head,base:'dev',tip,mergeBase:tip,
  generation:require('node:crypto').createHash('sha256').digest('hex'),
  definitions:[],scope:'application',labels:['two-way-door'],state:'open',draft:false}
function fixture(change={}) {
  const s = {...current,...change}
  const ticket = begin(s)
  const report = {...ticket.request,reviewer:'reader',fresh:true,independent:true,complete:true,
    reversible:true,customMatch:false,reason:'Revert restores the old text.'}
  const pull = {number:3,head:{sha:head,ref:'topic',repo:{full_name:repo}},base:{ref:'dev',sha:tip,repo:{full_name:repo}},
    user:{login:'dev1'},state:'open',draft:false,mergeable:true,mergeable_state:'clean',labels:[{name:'two-way-door'}]}
  const runs = ['Check','Harness'].map((name,i)=>({name,id:i+21,path:'.github/workflows/'+name.toLowerCase()+'.yml',
    event:i?'pull_request_target':'pull_request',pull_requests:[pull],head_sha:head,status:'completed',conclusion:'success'}))
  const checks = runs.map(r=>({name:r.name,state:'SUCCESS',link:'https://github.com/'+repo+'/actions/runs/'+r.id+'/job/88'}))
  const calls = []
  const run = (cmd,args,input) => {
    if (cmd==='git' && args[0]==='rev-parse') return tip
    if (cmd==='git' && args[0]==='status') return ''
    if (cmd==='git' && args.includes('--is-shallow-repository')) return 'false'
    if (cmd==='git' && args.includes('merge-base')) {
      if (args.at(-1)===head || args.at(-2)===head) return s.mergeBase
      return args.at(-1)===s.mergeBase ? s.mergeBase : 'd'.repeat(40)
    }
    if (cmd==='git' && args.includes('ls-tree')) return ''
    if (cmd==='git' && args.includes('diff')) return s.scope==='harness'?'AGENTS.md\0':'app.js\0'
    if (cmd==='bash') return input==='AGENTS.md\n'?input:''
    assert.equal(cmd,'gh')
    if (args[0]==='repo') return JSON.stringify({nameWithOwner:repo})
    if (args[0]==='workflow') {calls.push(JSON.parse(input));return ''}
    if (args[0]==='pr') return JSON.stringify(checks)
    assert.equal(args[0],'api')
    if (args[1]==='repos/'+repo) return JSON.stringify({allow_squash_merge:true})
    if (args[1].endsWith('/events')) return s.generation===current.generation?'[[]]':'[[{"id":4,"event":"reopened"}]]'
    if (args[1].endsWith('/merge')) {calls.push(args);return '{"merged":true}'}
    if (args[1].includes('/actions/runs?')) return JSON.stringify([{workflow_runs:runs}])
    if (args[1].endsWith('/pulls/3')) return JSON.stringify(pull)
    throw Error('unexpected '+args)
  }
  return {s,ticket,report,pull,runs,checks,calls,run}
}

test('only an enabled final handoff dispatches the current independent decision',()=>{
  for (const change of [{},{base:'main'},{base:'test'},{draft:true},{scope:'mixed'},{scope:'harness'},
    {labels:['one-way-door']},{mergeBase:head}]) {
    const {s,ticket,report,run,calls}=fixture(change)
    for (const enabled of [false,undefined,true]) {
      requestMerge({ticket,report},s,enabled,run)
      assert.equal(calls.length,Number(enabled===true && !Object.keys(change).length))
    }
  }
})

test('a clean PR keeps its checks after an unrelated dev merge',()=>{
  const previous='c'.repeat(40)
  const f=fixture({mergeBase:previous})
  f.runs[0].pull_requests=[{...f.pull,base:{ref:'dev',sha:previous}}]
  assert.equal(requestMerge(f,f.s,true,f.run),'requested')
  f.calls.pop()
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
  assert.ok(f.calls[0].includes('sha='+head))
})

test('dispatch to dev merges once, pinned to the reviewed head',()=>{
  const {s,ticket,report,run,calls}=fixture()
  requestMerge({ticket,report},s,true,run)
  const evidence=JSON.parse(calls.shift().review)
  merge(evidence,{repo,tip,enabled:true},run)
  assert.equal(calls.length,1)
  assert.equal(calls[0][1],'repos/org/app/pulls/3/merge')
  assert.ok(calls[0].includes('sha='+head))
})

test('uncertain or changed evidence always leaves the PR open',()=>{
  for (const alter of [
    f=>f.context.enabled=false, f=>f.context.tip=head, f=>f.context.repo='fork/app',
    f=>f.report.reviewer='worker', f=>f.report.independent=false, f=>f.report.reversible=false,
    f=>{delete f.ticket.request.id;delete f.report.id},
    f=>f.runs.push({id:45,path:'other.yml',conclusion:'startup_failure'}),
    f=>f.pull.head.ref='main', f=>f.pull.mergeable=false, f=>f.pull.mergeable=null,
    f=>f.s.generation='changed', f=>f.pull.labels.push({name:'one-way-door'}), f=>f.s.scope='harness',
    f=>f.pull.head.repo.full_name='fork/app', f=>f.pull.draft=true, f=>f.pull.mergeable_state='blocked',
    f=>f.pull.base.ref='main', f=>f.pull.base.sha=head, f=>f.pull.head.sha=tip,
    f=>f.checks.pop(), f=>f.checks.push({name:'external',state:'FAILURE'}),
    f=>f.checks[0].state='PENDING', f=>f.checks[1].state='SKIPPED',
    f=>f.runs[0].path='other', f=>f.runs[1].head_sha=tip, f=>f.runs[0].pull_requests=[],
    f=>f.runs.push({...f.runs[0],id:30,status:'queued'}), f=>f.runs[1].conclusion='failure'
  ]) {
    const f=fixture()
    f.context={repo,tip,enabled:true}
    alter(f)
    assert.throws(()=>merge(f,f.context,f.run),String(alter))
    assert.equal(f.calls.length,0)
  }
})
test('latest successful run replaces a prior startup failure',()=>{
  const f=fixture()
  f.runs.unshift({...f.runs[0],id:9,conclusion:'startup_failure'})
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
})
test('a newer run for a different PR cannot displace this PR result',()=>{
  const f=fixture()
  f.runs.push({...f.runs[0],id:51,pull_requests:[{...f.pull,number:8}]})
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
})
test('additional successful checks require evidence for the same PR and base',()=>{
  const f=fixture()
  f.checks.push({name:'custom',state:'SUCCESS',link:'https://github.com/org/app/actions/runs/47/job/990'})
  f.runs.push({...f.runs[0],path:'.github/workflows/custom.yml',id:47,
    pull_requests:[{...f.pull,base:{...f.pull.base,sha:'c'.repeat(40)}}]})
  assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run))
  assert.equal(f.calls.length,0)
})
test('accept an additional current check from the same PR',()=>{
  const f=fixture()
  f.checks.push({name:'custom',state:'SUCCESS',link:'https://github.com/org/app/actions/runs/47/job/990'})
  f.runs.push({...f.runs[0],path:'.github/workflows/custom.yml',id:47})
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
})
test('merge commit fallback for repositories that disable squash',()=>{
  const f=fixture()
  const run=(cmd,args,input)=>{
    if(cmd==='gh' && args[1]==='repos/'+repo) return JSON.stringify({allow_merge_commit:true,allow_squash_merge:false})
    return f.run(cmd,args,input)
  }
  merge(f,{repo,tip,enabled:true},run)
  assert.ok(f.calls[0].includes('merge_method=merge'))
})
