'use strict'

const fs = require('node:fs')
const file = '.github/harness-config.json'
const {roles, validateReviewers} = require('./review-settings.cjs')
function defaults(protection) {
  return {
    version:1, skills:{grill:false, maintain:false},
    checks:{format:true, lint:true, types:true, tests:true},
    commitHook:true, protectMain:['existing','available'].includes(protection), dependabot:false, autoMerge:true,
    reviewers:Object.fromEntries(roles.map(role => [role,null]))
  }
}

const providers = ['agents','claude']
const skills = ['grill','maintain']
function validate(cfg) {
  if (cfg?.version !== 1 ||
      ('autoMerge' in cfg && typeof cfg.autoMerge !== 'boolean') ||
      !['commitHook','dependabot','protectMain'].every(k=>typeof cfg[k] === 'boolean') ||
      !skills.every(k=>typeof cfg.skills?.[k] === 'boolean') ||
      !['format','lint','types','tests'].every(k=>typeof cfg.checks?.[k] === 'boolean')) {
    throw Error('Invalid project settings. Check '+file+' against the last commit.')
  }
  validateReviewers(cfg.reviewers)
  return cfg
}

function load() {
  let cfg
  const original = fs.readFileSync(file,'utf8')
  try { cfg = JSON.parse(original) }
  catch { throw Error('Invalid JSON in '+file+'. Restore or correct it before retrying.') }
  return {cfg:validate(cfg),original}
}

function locations(provider,skill,enabled) {
  const active = '.'+provider+'/skills/'+skill
  const inactive = '.github/disabled-skills/'+provider+'-'+skill
  return enabled ? [active,inactive] : [inactive,active]
}

function install(cfg = load().cfg, previous, moved=[]) {
  for (const skill of skills) {
    if (previous?.skills[skill] === cfg.skills[skill]) continue
    for (const provider of providers) {
      const [destination,source] = locations(provider,skill,cfg.skills[skill])
      if (fs.existsSync(destination)) {
        if (!fs.existsSync(source) && fs.existsSync(destination+'/SKILL.md')) continue
        throw Error('Resolve skill conflict at '+destination+' before retrying.')
      }
      if (!fs.existsSync(source+'/SKILL.md')) throw Error('Restore '+source+' before retrying.')
      fs.mkdirSync(require('node:path').dirname(destination),{recursive:true})
      fs.renameSync(source,destination)
      moved.push([destination,source])
    }
  }
}

function save(original, cfg) {
  validate(cfg)
  const lock = file+'.lock'
  const backup = lock+'/previous'
  const pending = lock+'/next'
  let published = false
  const moved = []
  if (fs.existsSync(lock)) throw Error('Another save may be active. Check '+lock+' before retrying.')
  fs.mkdirSync(lock)
  try {
    fs.writeFileSync(pending, JSON.stringify(cfg,null,2)+'\n',{flag:'wx'})
    fs.renameSync(file,backup)
    if (fs.readFileSync(backup,'utf8') !== original) throw Error('Settings changed. Reload and retry.')
    install(cfg,JSON.parse(original),moved)
    // Exclusive publication protects edits created while the old file is parked.
    fs.linkSync(pending,file)
    published = true
  } catch (err) {
    for (const [to,from] of moved.reverse()) fs.renameSync(to,from)
    if (fs.existsSync(backup)) {
      if (fs.existsSync(file)) throw Error('Concurrent edit. Reconcile '+backup+' and '+file+' before retrying.')
      fs.linkSync(backup,file)
      fs.unlinkSync(backup)
    }
    throw err
  } finally {
    if (fs.existsSync(pending)) fs.unlinkSync(pending)
    if (published) fs.unlinkSync(backup)
    if (!fs.readdirSync(lock).length) fs.rmdirSync(lock)
  }
}

module.exports = {file, roles, defaults, validate, load, install, save, locations, providers, skills}
