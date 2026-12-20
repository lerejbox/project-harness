'use strict'
const {execFileSync} = require('node:child_process')
const {readFileSync} = require('node:fs')

// Only the leading closing lines count. Examples and the rest of the PR are prose.
function targets(body) {
  const lines = (body || '').split(/\r?\n/)
  while (lines.length && !lines[0].trim()) lines.shift()
  if (lines[0] === '## Summary') lines.shift()
  const issues = new Set()
  for (const line of lines) {
    if (!line.trim() && !issues.size) continue
    if (!issues.size && /^Merge after #\d+$/.test(line)) continue
    const match = /^Closes #([1-9]\d*)\s*$/.exec(line)
    if (!match) break
    issues.add(match[1])
  }
  return issues
}

function settle(repo,event,api) {
  const number = event.inputs ? JSON.parse(event.inputs.review).ticket.request.scope.pr :
    event.action === 'closed' && event.pull_request?.merged && event.pull_request.number
  if (!Number.isSafeInteger(number) || number < 1) return
  const pr = api('pulls/'+number)
  if (pr.number !== number || !pr.merged || pr.base.ref !== 'dev' ||
      pr.base.repo.full_name !== repo || pr.head.repo?.full_name !== repo) return
  if (!/^[a-f0-9]{40}$/.test(pr.merge_commit_sha)) throw Error('Missing merge commit')
  const body = 'Delivered in #'+number+' on dev at '+pr.merge_commit_sha+'.'
  for (const id of targets(pr.body)) {
    const route = 'issues/'+id
    const issue = api(route)
    if (issue.pull_request || issue.state !== 'open') continue
    // GitHub renders task lists as checkboxes and escapes examples inside code.
    if (issue.body?.trim() && !issue.body_html?.trim()) throw Error('Missing rendered body for #'+id)
    const tasks = issue.body_html?.match(/<input\s[^>]*>/g)
    if (!tasks?.every(tag => tag.includes('class="task-list-item-checkbox"') && /\schecked(?:=|\s|>)/.test(tag))) {
      console.log('Check unfinished or missing tasks on #'+id)
      continue
    }
    const comments = route+'/comments'
    if (issue.comments === 0 || !api(comments).some(c=>c.body === body && c.user?.login === 'github-actions[bot]')) {
      api(comments,{body})
    }
    api(route,{state:'closed',state_reason:'completed'})
  }
}

if (require.main === module) {
  const repo = process.env.GITHUB_REPOSITORY
  settle(repo,JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH,'utf8')),(path,fields)=>{
    const args = ['api','repos/'+repo+'/'+path]
    if (fields) args.push('--method',fields.state ? 'PATCH' : 'POST','--input','-')
    else if (/^issues\/\d+$/.test(path)) args.push('-H','Accept: application/vnd.github.full+json')
    else if (path.endsWith('/comments')) args.push('--paginate','--slurp')
    const result = JSON.parse(execFileSync('gh',args,{encoding:'utf8',input:JSON.stringify(fields)}))
    return Array.isArray(result) ? result.flat() : result
  })
}
module.exports = {settle}
