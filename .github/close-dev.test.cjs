'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const repo = 'org/app'
const sha = 'a'.repeat(40)
// GitHub's full issue response includes rendered GFM alongside the original Markdown.
const done = '<input type="checkbox" id="" disabled="" class="task-list-item-checkbox" aria-label="Completed task" checked="">'
const pending = '<input type="checkbox" id="" disabled="" class="task-list-item-checkbox" aria-label="Incomplete task">'
function fixture() {
  const pull = {number:7,merged:true,merge_commit_sha:sha,base:{ref:'dev',repo:{full_name:repo}},
    head:{repo:{full_name:repo}},body:'## Summary\n\nCloses #8\nCloses #9\nCloses #8\n\nSee #12\nCloses #13'}
  const writes = []
  const api = (path,fields) => {
    if (path==='pulls/7') return pull
    if (fields) {writes.push([path,fields]); return {}}
    if (path.endsWith('/comments')) return []
    assert.match(path,/^issues\/[89]$/)
    return {comments:0,state:'open',body:'- [x] Done',body_html:done+' Done'}
  }
  return {pull,writes,api}
}
test('manual and automated dev merges comment then close each explicit issue once',()=>{
  const {settle} = require('./close-dev.cjs')
  for (const event of [{action:'closed',pull_request:{merged:true,number:7}},
    {inputs:{review:JSON.stringify({ticket:{request:{scope:{pr:7}}}})}}]) {
    const f=fixture()
    settle(repo,event,f.api)
    assert.deepEqual(f.writes.map(([path])=>path),['issues/8/comments','issues/8','issues/9/comments','issues/9'])
    assert.match(f.writes[0][1].body,/#7.*dev.*aaaaaaa/)
    assert.equal(f.writes[1][1].state_reason,'completed')
  }
})

const {settle} = require('./close-dev.cjs')
const event = {action:'closed',pull_request:{merged:true,number:7}}
test('ignore unmerged, fork, retargeted or unrelated PRs and examples',()=>{
  for (const patch of [{merged:false},{number:4},{base:{ref:'main'}},{head:{repo:{full_name:'fork/app'}}},
    ...['> Closes #8','    Closes #8','Closes org/app#8','See #8','~~~\nCloses #8\n~~~','## Summary\n\nSee also\nCloses #8'].map(body=>({body}))]) {
    const f=fixture()
    Object.assign(f.pull,patch)
    settle(repo,event,f.api)
    assert.deepEqual(f.writes,[])
  }
})
test('skip unfinished tasks, missing tasks, closed issues and PR numbers',()=>{
  for(const patch of [{body:'- [x] Done\n- [ ] Pending',body_html:done+' Done'+pending+' Pending'},
    {body:null,body_html:null},{state:'closed'},{pull_request:{}}]) {
    const f=fixture()
    settle(repo,event,(path,fields)=>({...f.api(path,fields),...(path.startsWith('issues/')?patch:{})}))
    assert.deepEqual(f.writes,[])
  }
})
for (const [name,body,body_html,close] of [
  ['only a fenced task','~~~\n- [x] done\n~~~','<pre><code>- [x] done\n</code></pre>',false],
  ['pending numbered task after checked bullet','- [x] done\n\n1. [ ] pending',
    '<ul><li>'+done+' done</li></ul><ol><li>'+pending+' pending</li></ol>',false],
  ['completed task and fenced example','- [x] done\n\n```md\n- [ ] pending\n```',
    '<ul><li>'+done+' done</li></ul><pre><code>- [ ] pending\n</code></pre>',true],
  ['completed numbered list','1. [X] first\n2. [x] last',
    '<ol><li>'+done+' first</li><li>'+done+' last</li></ol>',true],
  ['prose without tasks','No tasks','<p>No tasks</p>',false]
]) test(name,()=>{
  const f=fixture()
  f.pull.body='Closes #8'
  settle(repo,event,(path,fields)=>path==='issues/8' && !fields
    ? {state:'open',comments:0,body,body_html} : f.api(path,fields))
  assert.deepEqual(f.writes,close ? [
    ['issues/8/comments',{body:'Delivered in #7 on dev at '+sha+'.'}],
    ['issues/8',{state:'closed',state_reason:'completed'}]
  ] : [])
})
test('a comment failure stops closure and a retry reuses existing evidence',()=>{
  const f=fixture()
  f.pull.body='Closes #8'
  assert.throws(()=>settle(repo,event,(path,fields)=>{
    if(fields) throw Error('comment failed')
    return f.api(path)
  }),/comment failed/)
  let comment
  assert.throws(()=>settle(repo,event,(path,fields)=>{
    if(fields?.state) throw Error('close failed')
    if(fields) comment={...fields,user:{login:'github-actions[bot]'}}
    return f.api(path,fields)
  }),/close failed/)
  settle(repo,event,(path,fields)=>path.endsWith('/comments') && !fields?[comment]:{...f.api(path,fields),comments:1})
  assert.deepEqual(f.writes.map(([p])=>p),['issues/8/comments','issues/8'])
})
test('both routes have write access and invoke the same helper after merge',()=>{
  const read = name=>require('node:fs').readFileSync(__dirname+'/workflows/'+name+'.yml','utf8')
  for(const name of ['close-dev','dev-merge']){
    const yaml=read(name)
    assert.match(yaml,/issues: write/)
    assert.match(yaml,/run: node \.github\/close-dev\.cjs/)
  }
  assert.match(read('close-dev'),/branches: \[dev\][\s\S]*types: \[closed\][\s\S]*pull_request\.merged/)
  assert.match(read('dev-merge'),/dev-merge\.cjs[\s\S]*close-dev\.cjs/)
})
test('a populated issue without rendered Markdown reports the missing field',()=>{
  const f=fixture()
  f.pull.body='Closes #8'
  assert.throws(()=>settle(repo,event,(path,fields)=>path==='issues/8' && !fields
    ? {state:'open',body:'- [x] Done'} : f.api(path,fields)),/Missing rendered body for #8/)
  assert.deepEqual(f.writes,[])
})
