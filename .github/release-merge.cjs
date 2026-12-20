'use strict'
const {execFileSync} = require('node:child_process')
const {readFileSync} = require('node:fs')

// Run only the trusted main checkout. The PR and the dispatch inputs are data.
function promote({repo,base,head,pr,version,enabled},request) {
  if (enabled!==true || !/^[1-9]\d*$/.test(pr) || !/^[a-f0-9]{40}$/.test(head) ||
      !/^v\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(version)) throw Error('Invalid or disabled release')
  const root='repos/'+repo
  const route=root+'/pulls/'+pr
  function current() {
    const p=request(['api',route])
    const notes=p.body?.replaceAll('\r\n','\n').trim()
    if (p.state!=='open' || p.draft!==false || p.mergeable!==true || p.mergeable_state!=='clean' ||
        p.head.repo.full_name!==repo || p.head.ref!=='dev' || p.head.sha!==head ||
        p.base.repo.full_name!==repo || p.base.ref!=='main' || p.base.sha!==base ||
        p.title!=='Release '+version || !notes?.endsWith('\n## Source\n'+head) ||
        !/^## Summary\n[\s\S]*\S/.test(notes.split('\n## Source\n')[0])) throw Error('Release changed or blocked')
    return notes
  }
  const notes=current()
  const options=request(['api',root])
  if (options.allow_merge_commit!==true || (options.delete_branch_on_merge!==false &&
      !request(['api',root+'/rules/branches/dev']).some(rule=>rule.type==='deletion')))
    throw Error('Require merge commits and protection against deleting dev')
  const runs=request(['api',root+'/actions/runs?head_sha='+head+'&per_page=100','--paginate','--slurp'])
    .flatMap(page=>page.workflow_runs)
  const checks=request(['pr','checks',pr,'--repo',repo,'--json','name,state,link'])
  if (checks.some(c=>c.state!=='SUCCESS')) throw Error('Release checks incomplete')
  const byWorkflow=new Map()
  for (const run of runs) {
    if (run.head_sha!==head) continue
    const linked=run.pull_requests?.find(p=>String(p.number)===pr)
    if (!linked && run.pull_requests?.length) continue
    if (run.conclusion!=='startup_failure' && (linked?.head?.sha!==head ||
        linked.base?.ref!=='main' || linked.base.sha!==base)) continue
    const key=run.path+':'+run.event
    if (!byWorkflow.has(key) || byWorkflow.get(key).id<run.id) byWorkflow.set(key,run)
  }
  if ([...byWorkflow.values()].some(r=>r.conclusion==='startup_failure'))
    throw Error('Workflow failed to start')
  for (const [name,event] of [['Check','pull_request'],['Harness','pull_request_target']]) {
    const path='.github/workflows/'+name.toLowerCase()+'.yml'
    const latest=runs.filter(r=>r.path===path && r.event===event &&
      (!r.pull_requests?.length || r.pull_requests.some(p=>String(p.number)===pr)))
      .sort((a,b)=>b.id-a.id)[0]
    const jobs=checks.filter(c=>c.name===name)
    if (!Number.isSafeInteger(latest?.id) || latest.head_sha!==head ||
        latest.status!=='completed' || latest.conclusion!=='success' ||
        !latest.pull_requests?.some(p=>String(p.number)===pr && p.head.sha===head &&
          p.base.ref==='main' && p.base.sha===base) ||
        jobs.length!==1 || !jobs[0].link?.startsWith('https://github.com/'+repo+'/actions/runs/'+latest.id+'/job/'))
      throw Error('No current '+name+' result on this release')
  }
  if (current()!==notes) throw Error('Release notes changed')
  const result=request(['api',route+'/merge','--method','PUT','-f','sha='+head,'-f','merge_method=merge'])
  if (result.merged!==true || !/^[a-f0-9]{40}$/.test(result.sha)) throw Error('Merge not confirmed')
  return result.sha
}

if (require.main===module) {
  const {GITHUB_EVENT_PATH,GITHUB_EVENT_NAME,GITHUB_REF,GITHUB_REPOSITORY:repo,GITHUB_SHA:base}=process.env
  if (GITHUB_EVENT_NAME!=='workflow_dispatch' || GITHUB_REF!=='refs/heads/main') throw Error('Expected main dispatch')
  const {pr,head,version}=JSON.parse(readFileSync(GITHUB_EVENT_PATH,'utf8')).inputs
  const enabled=repo==='lerejbox/project-harness' || require('./harness-settings.cjs').load().cfg.autoMerge
  console.log(promote({repo,base,head,pr,version,enabled},args=>
    JSON.parse(execFileSync('gh',args,{encoding:'utf8',maxBuffer:16*1024*1024,timeout:30000}))))
}
module.exports={promote}
