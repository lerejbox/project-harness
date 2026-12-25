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
  const results = runs.map((r,i)=>({name:r.name,details_url:checks[i].link,app:{slug:'github-actions'},
    head_sha:head,status:'completed',conclusion:'success'}))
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
    if (args[1]==='repos/'+repo+'/commits/'+head+'/check-runs?per_page=100') {
      assert.deepEqual(args.slice(2),['--paginate','--slurp'])
      return JSON.stringify([results.slice(0,2),results.slice(2)].map(check_runs=>({total_count:results.length,check_runs})))
    }
    if (args[1].endsWith('/pulls/3')) return JSON.stringify(pull)
    throw Error('unexpected '+args)
  }
  return {s,ticket,report,pull,runs,checks,results,calls,run}
}

function withGitGuardian() {
  const f=fixture()
  const name='GitGuardian Security Checks', link='https://dashboard.gitguardian.com'
  f.checks.push({name,state:'SUCCESS',link})
  f.results.push({name,details_url:link,app:{slug:'gitguardian'},head_sha:head,
    pull_requests:[],status:'completed',conclusion:'success'})
  return f
}

test('GitGuardian can pass on the reviewed commit without listing a PR',()=>{
  const f=withGitGuardian()
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
  assert.ok(f.calls[0].includes('sha='+head))
})

test('one PR row for two outside apps requires both results to pass',()=>{
  const f=withGitGuardian()
  const other={...f.results[2],app:{slug:'another-app'},details_url:'https://other.example'}
  f.results.push(other)
  other.conclusion='failure'
  assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run))
  assert.equal(f.calls.length,0)
  other.conclusion='success'
  merge(f,{repo,tip,enabled:true},f.run)
  assert.equal(f.calls.length,1)
})

test('a green PR summary cannot override missing or unsuccessful GitGuardian evidence',()=>{
  for (const change of [{conclusion:'failure'},{conclusion:'cancelled'},{status:'in_progress',conclusion:null},
    {head_sha:tip},{app:null},{app:{slug:'github-actions'}},{details_url:'https://other.example'},null]) {
    const f=withGitGuardian()
    if (change) Object.assign(f.results[2],change)
    else f.results.pop()
    assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run),/Check results changed|Unverified result|Additional check/)
    assert.equal(f.calls.length,0)
  }
})

test('an unreadable check page stops the merge',()=>{
  const f=withGitGuardian()
  const run=(cmd,args,input)=>{
    if (args[1]?.includes('/check-runs?')) throw Error('Checks API unavailable')
    return f.run(cmd,args,input)
  }
  assert.throws(()=>merge(f,{repo,tip,enabled:true},run),/Checks API unavailable/)
  assert.equal(f.calls.length,0)
})

test('GitGuardian cannot stand in for either required job even with its name and link',()=>{
  for (const i of [0,1]) {
    const f=withGitGuardian()
    f.results[i].app=f.results[2].app
    assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run),/Missing current/)
    assert.equal(f.calls.length,0)
  }
})

test('a duplicate PR result cannot hide an unsuccessful commit check',()=>{
  const f=withGitGuardian()
  f.checks.push(f.checks[2])
  f.results.push({...f.results[2],name:'Other',conclusion:'failure'})
  assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run),/Unverified result/)
  assert.equal(f.calls.length,0)
})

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
function withCustomAction(base) {
  const f=fixture()
  f.checks.push({name:'custom',state:'SUCCESS',link:'https://github.com/org/app/actions/runs/47/job/990'})
  f.results.push({...f.results[0],name:'custom',details_url:f.checks[2].link})
  f.runs.push({...f.runs[0],path:'.github/workflows/custom.yml',id:47,
    pull_requests:[{...f.pull,base:{...f.pull.base,sha:base}}]})
  return f
}
function repeatedJob(name,conclusion='success') {
  const f=name==='custom'?withCustomAction(tip):withGitGuardian()
  const job=f.results.find(r=>r.name===name)
  const latest=f.runs.find(r=>r.path==='.github/workflows/'+name.toLowerCase()+'.yml')
  const earlier={...latest,id:10,conclusion}
  f.runs.push(earlier)
  f.results.push({...job,details_url:'https://github.com/org/app/actions/runs/10/job/77',conclusion})
  return {f,job,latest,earlier}
}

for (const name of ['Harness','Check','custom']) {
  test(name+' accepts one current PR row despite earlier runs of the same job',()=>{
    for (const conclusion of ['success','failure','cancelled']) {
      const {f}=repeatedJob(name,conclusion)
      merge(f,{repo,tip,enabled:true},f.run)
      assert.equal(f.calls.length,1)
      assert.ok(f.calls[0].includes('sha='+head))
    }
  })

  test(name+' refuses a failed or pending newest run even with an older green row',()=>{
    for (const conclusion of ['failure',null]) {
      const {f,latest,job}=repeatedJob(name)
      const state={status:conclusion?'completed':'in_progress',conclusion}
      Object.assign(latest,state)
      Object.assign(job,state)
      f.checks.find(c=>c.name===name).link=f.results.at(-1).details_url
      assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run))
      assert.equal(f.calls.length,0)
    }
  })
}

test('a matching job name cannot retire a result from another workflow, event or commit',()=>{
  for (const change of [{path:'other.yml'},{event:'push'},{head_sha:tip}]) {
    const {f,earlier}=repeatedJob('Harness','failure')
    Object.assign(earlier,change)
    assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run))
    assert.equal(f.calls.length,0)
  }
})

test('additional successful checks require evidence for the same PR and base',()=>{
  const f=withCustomAction('c'.repeat(40))
  assert.throws(()=>merge(f,{repo,tip,enabled:true},f.run))
  assert.equal(f.calls.length,0)
})
test('accept an additional current check from the same PR',()=>{
  const f=withCustomAction(tip)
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
