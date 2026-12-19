'use strict'

const fs = require('node:fs')
const path = require('node:path')
const {spawnSync} = require('node:child_process')
const {validEffort} = require('./review-settings.cjs')
const {env} = process

function run(cmd,...args) {
  return spawnSync(cmd,args,{encoding:'utf8',timeout:8000,windowsHide:true})
}
function bash() {
  if (process.platform !== 'win32') return 'bash'
  const git = run('git','--exec-path')
  if (git.status !== 0) throw Error('Install Git for Windows and retry from Git Bash.')
  return path.resolve(git.stdout.trim(),'../../../bin/bash.exe')
}
function providerCommand(provider,...args) {
  // Windows npm installs shell launchers alongside the .cmd wrappers.
  return process.platform === 'win32' ?
    run(bash(),'-c','exec "$@"','harness',provider,...args) : run(provider,...args)
}
function installed() {
  return ['codex','claude'].filter(name => {
    const result = providerCommand(name,'--version')
    if (result.status !== 0) return false
    if (name === 'codex') return /^codex-cli \d+\./.test(result.stdout)
    const version = /^(\d+)\.(\d+)\.(\d+) \(Claude Code\)/.exec(result.stdout)
    if (!version) return false
    // Match the minimum supported by scripts/setup and scripts/bug-review.
    const [,major,minor,patch] = version.map(Number)
    return major > 2 || (major === 2 && (minor > 1 || (minor === 1 && patch >= 333)))
  })
}
function models(provider) {
  if (provider === 'claude') {
    // Stable CLI aliases. The CLI does not expose a machine-readable account list.
    return ['opus','sonnet','haiku'].map(model=>({
      model, efforts:model === 'haiku' ? [null] : ['low','medium','high']
    }))
  }
  const home = env.CODEX_HOME || path.join(require('node:os').homedir(),'.codex')
  let cache
  try { cache = JSON.parse(fs.readFileSync(path.join(home,'models_cache.json'),'utf8')) }
  catch { return [] }
  if (!Array.isArray(cache?.models)) return []
  return cache.models.flatMap(entry=>{
    if (entry?.visibility !== 'list' || !Array.isArray(entry.supported_reasoning_levels)) return []
    const model = entry.slug
    const efforts = entry.supported_reasoning_levels.map(row=>row?.effort)
      .filter(effort=>validEffort(provider,model,effort))
    return efforts.length ? [{model,efforts}] : []
  })
}

function auth(provider) {
  const {status,stdout,stderr} = provider === 'codex' ?
    providerCommand(provider,'login','status') : providerCommand(provider,'auth','status','--json')
  if (status !== 0 && /403 forbidden|access denied/i.test(stdout+stderr)) return 'Sign-in status access denied'
  if (provider === 'codex') {
    if (/not logged in/i.test(stdout+stderr)) return 'sign in required'
    if (status === 0 && /logged in/i.test(stdout+stderr)) return 'signed in'
  } else {
    try {
      const {loggedIn} = JSON.parse(stdout)
      if (typeof loggedIn === 'boolean') return loggedIn ? 'signed in' : 'sign in required'
    } catch { /* An unsupported or failed status command leaves access unknown. */ }
  }
  return 'sign-in unverified'
}

module.exports = {run,bash,installed,models,auth}
