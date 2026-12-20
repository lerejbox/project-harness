'use strict'

const fs = require('node:fs')
const {stdin, stderr:screen, env} = process
const line = (s='') => screen.write(s+'\n')
const cancel = Symbol('cancel')
const help = {
  setup:'Set up an empty GitHub clone',
  'update --check':'Check official release tags',
  doctor:'Check tools, sign-in and protections',
  config:'Change project settings',
  'config show':'View current settings',
  'config reviewers':'Choose reviewer models and effort'
}
const usage = 'Run node .github/harness.cjs <command> from the project root, e.g. node .github/harness.cjs config show'
const command = process.argv.slice(2).join(' ')

const readline = require('node:readline')
const {file, defaults, roles, load, save} = require('./harness-settings.cjs')
const terminal = stdin.isTTY && screen.isTTY && env.TERM !== 'dumb'
const accent = s => terminal && !env.NO_COLOR ? '\x1b[1;36m'+s+'\x1b[0m' : s
const repository = env.HARNESS_REPOSITORY
let reader, answers
async function input() {
  if (terminal) {
    stdin.setRawMode(true)
    readline.emitKeypressEvents(stdin)
    stdin.resume()
    const k = await new Promise(resolve => stdin.once('keypress', (_,key) => resolve(key)))
    if (k.ctrl && ['c','d'].includes(k.name)) throw cancel
    return k.name
  }
  if (!reader) {
    reader = readline.createInterface({input:stdin, crlfDelay:Infinity})
    answers = reader[Symbol.asyncIterator]()
  }
  const {value,done} = await answers.next()
  if (done || ['no','n','/quit'].includes(value.trim().toLowerCase())) throw cancel
  return value.trim().toLowerCase()
}

const action = (text,value) => ({text,value})
const option = (obj,key,text) => ({text, toggle:()=>{obj[key] = !obj[key]}, checked:()=>obj[key]})
async function checklist(heading, rows, initial, back, hint='Ctrl+C Exit') {
  const items = rows.filter(row=>typeof row !== 'string')
  let pos = items.findIndex(row=>row.value === initial)
  for (;;) {
    if (terminal) screen.write('\x1b[H\x1b[2J')
    line(accent('  '+heading))
    let i = 0
    for (const row of rows) {
      if (typeof row === 'string') { line(row); continue }
      const label = typeof row.text === 'function' ? row.text() : row.text
      const text = (row.toggle ? row.checked() ? '[✓] ' : '[ ] ' : '')+label
      if (terminal) line(i === pos ? accent('  › '+text) : '    '+text)
      else line('  '+(i+1)+'  '+text)
      i++
    }
    line(terminal ? '\n  ↑↓ Move   Space Toggle   Enter Select   '+hint :
      '  Enter a number or press Enter ['+(pos+1)+']  '+hint)
    const key = await input()
    if (['0','escape','back'].includes(key) && back) return back
    if (terminal && ['up','down'].includes(key)) {
      pos = (pos+(key === 'up' ? -1 : 1)+items.length)%items.length
      continue
    }
    if (terminal && !['space','return','enter'].includes(key)) continue
    if (!terminal && ['y','yes'].includes(key) && initial === 'cancel') return 'save'
    let row = items[pos]
    if (!terminal && key && !['y','yes'].includes(key)) {
      if (!/^\d+$/.test(key) || !items[Number(key)-1]) continue
      row = items[Number(key)-1]
    }
    if (row.toggle) row.toggle()
    else if (key !== 'space') return row.value
  }
}

const protectionNote = {
  plan:'Unavailable on this GitHub plan',
  permission:'Ask a repository admin to enable it',
  existing:'Already enforced by GitHub',
  unknown:'Could not verify GitHub rules'
}
async function features(cfg, setup, fromMenu, protection) {
  const heading = setup ?
    repository+'  ·  '+env.HARNESS_VISIBILITY+'  ·  '+(env.HARNESS_BRANCH || 'main')+' (empty)' :
    'Project settings  ·  '+process.cwd()
  const locked = text=>'    🔒  '+text
  const local = () => cfg.commitHook ? 'before commit and in CI' : 'in CI'
  const rows = [
    '', accent('  Agent judgment'),
    locked('Implement          Write tests first, then implement'),
    locked('Review             Check requirements, code, bugs and security'),
    locked('Writing guide      Write clear agent instructions'),
    locked('Retro              Learn from mistakes in this project'),
    option(cfg.skills,'grill','Grill              Talk through a plan'),
    option(cfg.skills,'maintain','Maintain           Check project health on request'),
    action(()=> '    Reviewers          '+(Object.values(cfg.reviewers).some(Boolean) ?
      'Custom by role' : 'Use active agent and model')+'  ›','reviewers'),
    '', accent('  Automatic enforcement'),
    locked('Harness CI         Check project rules on pull requests'),
    option(cfg,'commitHook','Commit hook        Scan for secrets before commit'),
    locked('Push guard         Block direct pushes to main in this clone'),
    protection === 'available' ? option(cfg,'protectMain','Protect main       Require PRs and passing checks on GitHub') :
      '    '+(protection === 'existing' ? '🔒  ' : '[–] ')+'Protect main       '+(protectionNote[protection] || protectionNote.unknown),
    option(cfg,'dependabot','Dependabot         Security alerts and fix PRs'),
    '    Detect languages and install missing check tools automatically',
    option(cfg.checks,'format',()=> 'Format             Check formatting '+local()),
    option(cfg.checks,'lint',()=> 'Lint               Flag common mistakes '+local()),
    option(cfg.checks,'types','Types              Check types in PR CI only'),
    option(cfg.checks,'tests','Full test suite    Run project tests in PR CI only'),
    option(cfg,'autoMerge','Auto-merge         Target dev only. Merge reviewed, reversible changes after checks pass'),
    '    With either setting, /release attempts to merge to main after CI passes.',
    '', accent('  Others'),
    locked('Create dev branch  Push and check out dev. Keep main as default.'),
    ...(setup ? [
      '  Continuing pushes the first commit to main, then pushes and checks out dev.',
      action('Continue to install  →','apply')
    ] : [
      '  Deselecting GitHub options preserves existing remote settings.',
      action('Save changes  →','apply'), action('Cancel','cancel')
    ]),
    ...(fromMenu ? [action('← Back to commands','menu')] : [])
  ]
  for (;;) {
    const result = await checklist(heading,rows,'apply',fromMenu ? 'menu' : setup ? null : 'cancel')
    if (result !== 'reviewers') return result
    await reviewers(cfg,false)
  }
}

const {spawnSync} = require('node:child_process')
const {bash, installed, models, auth, run} = require('./harness-providers.cjs')
const providerLabel = {codex:'Codex',claude:'Claude Code'}
const descriptions = [
  'Does the code follow project rules?',
  'Does the change meet the issue requirements?',
  'What could break or give the wrong result?',
  'Could the change expose data or allow misuse?'
]
const back = name=>action('← Back to '+name,'back')
async function chooseReviewer() {
  const available = installed()
  for (;;) {
    const provider = await checklist('Provider',[
      action('Inherit session (default)  Use the active agent and model','inherit'),
      ...available.map(p=>action(providerLabel[p],p)),back('reviewers')
    ],'inherit','back')
    if (provider === 'back') return
    if (provider === 'inherit') return null
    const catalog = models(provider)
    const signIn = auth(provider)
    for (;;) {
      const selected = await checklist(providerLabel[provider]+'  ·  Model',[
        '  '+signIn,
        '  Account access is unverified. Reviews may share code and incur usage costs.',
        ...(catalog.length ? [provider === 'claude' ? '  CLI aliases' : '  Local model cache'] :
          ['  Model discovery unavailable. Sign in and refresh the CLI model list.']),
        ...catalog.map(entry=>action(entry.model,entry)),back('providers')
      ],catalog[0] ?? 'back','back')
      if (selected === 'back') break
      const {model, efforts} = selected
      const effort = await checklist(model+'  ·  Reasoning effort',[
        ...efforts.map(value=>action(value ?? 'No effort control',value)),back('models')
      ],efforts[0],'back')
      if (effort !== 'back') return {provider,model,effort}
    }
  }
}
async function reviewers(cfg,direct) {
  const selected = Object.fromEntries(roles.map(role=>[role,true]))
  let cursor = 'choose'
  for (;;) {
    const result = await checklist('AI reviewers',[
      '  🔒 All four reviews remain required.',
      '  Select roles to configure.',
      ...roles.map((role,i)=>option(selected,role,()=>role[0].toUpperCase()+role.slice(1).padEnd(12)+
        descriptions[i]+(cfg.reviewers[role] ? '\n                   '+behavior(cfg.reviewers[role]) : ''))),
      action('Configure reviewer model','choose'),
      ...(direct ? [action('Save reviewer settings','apply')] : []),
      back(direct ? 'commands' : 'features')
    ],cursor,'back')
    if (result !== 'choose') return result
    const targets = roles.filter(role=>selected[role])
    if (!targets.length) { cursor = 'back'; continue }
    const value = await chooseReviewer()
    if (value === undefined) continue
    for (const role of targets) cfg.reviewers[role] = value
    cursor = direct ? 'apply' : 'back'
  }
}

function setupCommand(...args) {
  if (!fs.existsSync('scripts/setup')) return {}
  return spawnSync(bash(),['scripts/setup',...args],{encoding:'utf8',timeout:30000})
}
const behavior = choice => choice ? [choice.provider,choice.model,choice.effort].filter(Boolean).join(' / ') : 'Inherit session'
function summary(cfg,old) {
  const rows = []
  for (const [group,keys] of [['skills',['grill','maintain']],['checks',['format','lint','types','tests']],
      ['', ['commitHook','protectMain','dependabot','autoMerge']],['reviewers',roles]]) {
    for (const key of keys) {
      const label = settings => {
        const value = group ? settings[group][key] : settings[key]
        return group === 'reviewers' ? behavior(value) : value ? 'on' : 'off'
      }
      if (!old || label(old) !== label(cfg)) {
        rows.push('  '+key.padEnd(16)+(old ? label(old)+' → ' : '')+label(cfg))
      }
    }
  }
  return rows
}

async function configure(direct) {
  const {cfg,original} = load()
  const old = JSON.parse(original)
  const result = direct ? await reviewers(cfg,true) :
    await features(cfg,false,false,setupCommand('--protection-status').stdout?.trim())
  if (result === 'back') return 'menu'
  if (result !== 'apply') throw cancel
  const changes = summary(cfg,old)
  if (!changes.length) return line('No changes.')
  const choice = await checklist('Pending changes  ·  '+process.cwd(),[
    ...changes,
    '  Commit these version-controlled settings to share them across this project.',
    '  Future reviews may send code to the chosen provider and incur usage costs.',
    action('Save changes','save'), action('Cancel','cancel')
  ],'cancel','cancel')
  if (choice !== 'save') throw cancel
  save(original,cfg)
  line('Settings saved. Active reviews remain unchanged.')
  if (cfg.commitHook && ['format','lint'].some(key =>
    cfg.checks[key] && (!old.commitHook || !old.checks[key]))) {
    const result = spawnSync(process.execPath,['.github/auto-checks.cjs','setup'],{stdio:['ignore','inherit','inherit']})
    if (result.status !== 0) {
      line('Local tools incomplete. Retry node .github/auto-checks.cjs setup.')
      process.exitCode = 1
    }
  }
  for (const [key,target] of [['protectMain','main'],['dependabot','dependabot']]) {
    if (cfg[key] && !old[key] && setupCommand('--enable-protection',target).status !== 0) {
      throw Error('Remote change unverified. Retry bash scripts/setup --enable-protection '+target)
    }
  }
}

function doctor(cfg) {
  const {providers, skills, locations} = require('./harness-settings.cjs')
  const problem = text => { line('  ! '+text); process.exitCode = 1 }
  line('Project diagnostics')
  if (fs.existsSync('.harness') || fs.existsSync('.github/harness-version')) {
    try {
      require('../package.cjs').verify()
      line('  Managed files match the installed manifest')
    } catch (e) { problem(e.message) }
  }
  if (run('git','rev-parse','--show-toplevel').status !== 0) problem('Run from the Git project root.')
  if (run('gh','auth','status').status !== 0) problem('GitHub sign-in unverified. Check gh auth status.')
  else line('  GitHub CLI signed in')
  if (!cfg) return line('  Setup pending. Run the installer in an empty GitHub clone.')
  if (run('git','rev-parse','--abbrev-ref','dev@{upstream}').stdout?.trim() !== 'origin/dev') {
    problem('Tracking unverified. Check dev and origin/dev before publishing.')
  }
  const hooks = run('git','config','--get','core.hooksPath').stdout?.trim()
  for (const [file,label] of [['pre-push','Push guard'],['pre-commit','Commit hook']]) {
    if (file === 'pre-commit' && !cfg.commitHook) continue
    try {
      if (hooks !== '.githooks') throw Error()
      fs.accessSync('.githooks/'+file,fs.constants.X_OK)
      line('  '+label+' configured')
    } catch {
      problem(label+' inactive. Restore .githooks/'+file+' and check core.hooksPath.')
    }
  }
  for (const provider of providers) {
    for (const skill of ['implement','standards-review','writing-for-agents','retro',...skills]) {
      const [expected,other] = locations(provider,skill,cfg.skills[skill] !== false)
      if (!fs.existsSync(expected+'/SKILL.md') || fs.existsSync(other)) {
        problem('Skill discovery mismatch. Restore '+expected+' and reconcile '+other+'.')
      }
    }
  }
  for (const workflow of ['check','harness']) {
    const file = '.github/workflows/'+workflow+'.yml'
    if (!fs.existsSync(file)) problem('CI missing. Restore '+file+'.')
  }
  const available = installed()
  const requested = Object.values(cfg.reviewers).filter(Boolean)
  if (!available.length) problem('Install Codex or Claude Code to run reviews.')
  for (const p of new Set([...available,...requested.map(r=>r.provider)])) {
    if (!available.includes(p)) {
      problem(providerLabel[p]+' missing. Install it or change reviewer settings. Reviews will stop.')
      continue
    }
    const status = auth(p)
    line('  '+providerLabel[p]+' installed · '+status)
    if (requested.some(r=>r.provider === p) && status !== 'signed in') {
      problem('Check '+p+' sign-in before reviews. No provider fallback.')
    }
    for (const r of requested.filter(r=>r.provider === p)) {
      if (!models(p).some(m=>m.model === r.model && m.efforts.includes(r.effort))) {
        problem('Model or effort unverified. Refresh '+p+' and check harness config reviewers.')
        break
      }
    }
  }
  const status = setupCommand('--protection-status').stdout?.trim()
  if (status === 'existing') line('  Protect main enforced by GitHub')
  else {
    const report = cfg.protectMain ? problem : line
    report('Protect main '+(status === 'available' ? 'absent' : 'unverified')+'. Check GitHub rules. CI alone cannot block pushes.')
  }
  if (cfg.autoMerge) {
    const workflow = run('gh','api','repos/{owner}/{repo}/actions/workflows/dev-merge.yml','--jq','.state')
    if (!fs.existsSync('.github/workflows/dev-merge.yml') || workflow.status!==0 || workflow.stdout.trim()!=='active') {
      problem('Auto-merge unverified. Check that dev-merge.yml is enabled on GitHub and installed locally.')
    } else line('  Auto-merge workflow active. Merge permissions unverified until the first eligible PR.')
  }
  if (cfg.dependabot) {
    for (const endpoint of ['vulnerability-alerts','automated-security-fixes']) {
      const result = run('gh','api','repos/{owner}/{repo}/'+endpoint)
      if (result.status !== 0 || (endpoint === 'automated-security-fixes' && !/"enabled"\s*:\s*true/.test(result.stdout))) {
        problem('Dependabot '+endpoint+' unverified. Check GitHub Code security settings.')
      }
    }
  }
  if (run(process.execPath,'.github/auto-checks.cjs','doctor').status !== 0) {
    problem('Local check tools unverified. Inspect node .github/auto-checks.cjs doctor.')
  }
  line('  Hook trust, model access and review execution unverified. Check each agent before use.')
  line('  Reviewer file access unverified. If reads fail, check Claude Code Read, Glob and Grep permissions or '+
    (process.platform === 'win32' ? 'Codex Windows elevated sandbox setup.' : 'Codex read-only sandbox settings.'))
}

async function main() {
  const configured = fs.existsSync(file)
  let menu = ['','help','--help','-h'].includes(command)
  const entries = Object.entries(help).filter(([key])=>configured ? key !== 'setup' : key !== 'update --check')
  const rows = ['  '+usage,...entries.map(([key,note])=>action(('harness '+key).padEnd(28)+note,key))]
  if (menu && !terminal && !repository) {
    for (const row of rows) line(row.text || row)
    return
  }
  for (;;) {
    const cmd = menu ? await checklist('Project Harness  ·  Commands',rows,configured ? 'config' : 'setup') : command
    if (cmd === 'setup') {
      if (configured) return line('Already initialized. Use harness config.')
      if (!repository) throw Error('Run the installer from the project root of an empty GitHub clone.')
      const cfg = defaults(env.HARNESS_PROTECTION)
      if (await features(cfg,true,menu,env.HARNESS_PROTECTION) === 'menu') continue
      process.stdout.write(JSON.stringify(cfg)+'\n')
      return
    }
    if (cmd === 'update' || cmd.startsWith('update ')) {
      if (!configured || !fs.existsSync('.harness/package.cjs')) throw Error('Updates require an installed project. Check the package with harness doctor.')
      return require('../package.cjs').update(cmd.split(' ').slice(1))
    }
    if (cmd === 'doctor') return doctor(configured ? load().cfg : null)
    if (!configured && fs.existsSync('.github/harness-choices')) {
      throw Error('Use your previous setup command to manage this installation.')
    }
    if (configured && cmd === 'config show') return line(summary(load().cfg).join('\n'))
    if (configured && ['config','config reviewers'].includes(cmd)) {
      if (await configure(cmd.endsWith('reviewers')) !== 'menu') return
      menu = true
    } else throw Error('Run setup first in a new clone. '+usage)
  }
}
main().finally(() => {
  reader?.close()
  if (stdin.isRaw) stdin.setRawMode(false)
  stdin.pause()
}).catch(err => {
  if (err !== cancel) line(err.message)
  process.exitCode = err === cancel ? 130 : 1
})
