'use strict'
const {readFileSync} = require('node:fs')
const {complete} = require('./door-event.cjs')
const {snapshot} = require('./door-snapshot.cjs')

function eligible({ticket,report}, current) {
  if (typeof ticket.request.id!=='string' || !ticket.request.id.trim()) return false
  const result = complete(ticket,report,current)
  return result.status === 'current' && result.door === 'two-way-door' &&
    current.base === 'dev' && current.mergeBase !== current.head &&
    !current.draft && current.scope === 'application'
}

// Only the final handoff can request a merge. Ordinary finish/watch calls are read-only.
function requestMerge(evidence,current,enabled,run) {
  if (enabled !== true || !eligible(evidence,current)) return 'manual'
  if (run('git',['rev-parse','HEAD']).trim() !== current.tip ||
      run('git',['status','--porcelain']).trim()) throw Error('Need a clean checkout of the reviewed dev tip')
  const review = JSON.stringify(evidence)
  run('gh',['workflow','run','dev-merge.yml','--repo',current.repo,'--ref','dev','--json'],
    JSON.stringify({review}))
  return 'requested'
}

function verifiedChecks(repo,pr,head,run) {
  const checks = JSON.parse(run('gh',['pr','checks',String(pr),'--repo',repo,'--json','name,state,link']))
  if (!Array.isArray(checks) || checks.some(c=>c.state !== 'SUCCESS')) throw Error('Checks incomplete')
  const pages = JSON.parse(run('gh',['api','repos/'+repo+'/commits/'+head+'/check-runs?per_page=100',
    '--paginate','--slurp']))
  const results = pages.flatMap(page=>page.check_runs)
  if (pages.some(p=>p.total_count!==results.length)) throw Error('Check results changed')
  const workflowPages = JSON.parse(run('gh',['api','repos/'+repo+'/actions/runs?head_sha='+head+'&per_page=100',
    '--paginate','--slurp']))
  const runs = workflowPages.flatMap(page=>page.workflow_runs)
  const owner = result=>runs.find(r=>result.details_url?.startsWith(
    'https://github.com/'+repo+'/actions/runs/'+r.id+'/job/'))

  // gh groups repeated jobs and same-name outside checks. Only a newer Actions run can retire a job.
  // https://github.com/cli/cli/blob/trunk/pkg/cmd/pr/checks/aggregate.go#L89-L113
  const remaining = results.slice()
  const current = checks.map(check=>{
    const index = remaining.findIndex(r=>r.name===check.name && r.details_url===check.link)
    if (index<0) throw Error('Unverified result for '+check.name)
    return remaining.splice(index,1)[0]
  })
  for (const result of remaining) {
    if (result.app?.slug!=='github-actions') {
      if (!checks.some(c=>c.name===result.name)) throw Error('Check results changed')
      current.push(result)
      continue
    }
    const old = owner(result)
    if (result.head_sha!==head || old?.head_sha!==head || !current.some(job=>{
      if (job.app?.slug!=='github-actions' || job.name!==result.name) return false
      const newer = owner(job)
      return newer?.head_sha===head && newer.id>old.id && newer.path===old.path && newer.event===old.event
    })) throw Error('Check results changed')
  }
  const verified = current.map(result=>{
    if (result.head_sha!==head || result.status!=='completed' || result.conclusion!=='success' ||
        typeof result.app?.slug!=='string' || !result.app.slug.trim()) throw Error('Unverified result for '+result.name)
    return {name:result.name,link:result.details_url,app:result.app.slug}
  })
  return {checks:verified,runs}
}

function requireGreen({repo,pr,head,tip,mergeBase},run) {
  // An earlier dev commit is usable only if the PR diff is identical.
  function checkedBase(sha) {
    if (sha===tip) return true
    if (!/^[a-f0-9]{40}$/.test(sha) || typeof sha!=='string') return false
    const common = other => run('git',['--no-replace-objects','merge-base','--all',other,sha]).trim()
    return common(tip)===sha && common(head)===mergeBase
  }
  const {checks,runs} = verifiedChecks(repo,pr,head,run)
  const forPR = run => run.pull_requests?.some(p=>p.number===pr && p.head.sha===head &&
    p.base.ref==='dev' && checkedBase(p.base.sha))
  const byWorkflow = new Map()
  for (const run of runs) {
    if (run.pull_requests?.length && !forPR(run)) continue
    const key = run.path+':'+run.event
    if (!byWorkflow.has(key) || byWorkflow.get(key).id < run.id) byWorkflow.set(key,run)
  }
  if ([...byWorkflow.values()].some(r=>r.conclusion==='startup_failure')) throw Error('Workflow failed to start')
  for (const check of checks.filter(c=>!['Check','Harness'].includes(c.name))) {
    if (check.app!=='github-actions') continue
    const owner = [...byWorkflow.values()].find(r=>check.link?.startsWith(
      'https://github.com/'+repo+'/actions/runs/'+r.id+'/job/'))
    if (!owner || !forPR(owner) || owner.head_sha!==head ||
        owner.status!=='completed' || owner.conclusion!=='success') {
      throw Error('Additional check not verified on this PR')
    }
  }
  for (const [name,event] of [['Check','pull_request'],['Harness','pull_request_target']]) {
    const path = '.github/workflows/'+name.toLowerCase()+'.yml'
    const latest = runs.filter(r=>r.path===path && r.event===event &&
      (!r.pull_requests?.length || r.pull_requests.some(p=>p.number===pr)))
      .sort((a,b)=>b.id-a.id)[0]
    const matches = checks.filter(c=>c.name===name)
    if (!Number.isSafeInteger(latest?.id) || latest.head_sha!==head || latest.status!=='completed' ||
        latest.conclusion!=='success' || !forPR(latest) ||
        matches.length!==1 || matches[0].app!=='github-actions' ||
        !matches[0].link.startsWith('https://github.com/'+repo+'/actions/runs/'+latest.id+'/job/')) {
      throw Error('Missing current '+name+' result')
    }
  }
}

// GitHub accepts only dispatches from writers. Never check out or execute PR code.
function merge(evidence,{repo,tip,enabled},run) {
  const {scope} = evidence.ticket.request
  const {pr,head,implementers} = scope
  if (enabled!==true || scope.repo!==repo || scope.tip!==tip || scope.base!=='dev' ||
      !Number.isSafeInteger(pr) || pr<1 || !/^[a-f0-9]{40}$/.test(head)) throw Error('Ineligible target')
  requireGreen(scope,run)
  const current = snapshot(pr,implementers,run)
  if (!eligible(evidence,current)) throw Error('Review no longer current')
  const route = 'repos/'+repo+'/pulls/'+pr
  const pull = JSON.parse(run('gh',['api',route]))
  if (pull.state!=='open' || pull.draft!==false || pull.mergeable!==true || pull.mergeable_state!=='clean' ||
      pull.head.repo.full_name!==repo || !pull.head.ref || ['main','dev'].includes(pull.head.ref) ||
      pull.head.sha!==head || pull.base.repo.full_name!==repo ||
      pull.base.ref!=='dev' || pull.base.sha!==tip ||
      JSON.stringify(pull.labels.map(l=>l.name).sort())!==JSON.stringify(current.labels)) {
    throw Error('PR changed or blocked')
  }
  const options = JSON.parse(run('gh',['api','repos/'+repo]))
  const method = options.allow_squash_merge===true ? 'squash' :
    options.allow_merge_commit===true ? 'merge' : options.allow_rebase_merge===true ? 'rebase' : null
  if (!method) throw Error('No confirmed merge method')
  const identity = p=>JSON.stringify([p.state,p.draft,p.mergeable,p.mergeable_state,p.head.repo.full_name,
    p.head.ref,p.head.sha,p.base.repo.full_name,p.base.ref,p.base.sha,p.labels.map(l=>l.name).sort()])
  if (identity(JSON.parse(run('gh',['api',route])))!==identity(pull)) throw Error('PR changed or blocked')
  const result = JSON.parse(run('gh',['api',route+'/merge','--method','PUT','-f','sha='+head,'-f','merge_method='+method]))
  if (result.merged!==true) throw Error('Merge not confirmed')
}

if (require.main===module) {
  const {GITHUB_EVENT_PATH,GITHUB_REPOSITORY,GITHUB_SHA,GITHUB_REF,GITHUB_EVENT_NAME} = process.env
  if (GITHUB_EVENT_NAME!=='workflow_dispatch' || GITHUB_REF!=='refs/heads/dev') throw Error('Expected dev dispatch')
  const {inputs} = JSON.parse(readFileSync(GITHUB_EVENT_PATH,'utf8'))
  const {run} = require('./door-review.cjs')
  merge(JSON.parse(inputs.review),{repo:GITHUB_REPOSITORY,tip:GITHUB_SHA,
    enabled:require('./harness-settings.cjs').load().cfg.autoMerge},run)
}
module.exports={requestMerge,merge}
