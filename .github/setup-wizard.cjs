'use strict'
// Prompts go to the terminal. The installer receives a plan only after confirmation.
const readline = require('node:readline')
const {stdin, stderr: screen} = process
const [mode, release, name, description, branch, selected, savedSkills, hook, rules, alerts,
  doors, savedPolicy, claude, codex, activeHook = hook] = process.argv.slice(2)
const rerun = mode === 'reconfigure'
const keepHook = rerun && activeHook === 'yes'
const fixed = rerun && ['python','typescript'].includes(savedPolicy)
const steps = fixed ? [1,2,5] : rerun ? [1,2,4,5] : [1,2,3,4,5]
const editable = rerun ? steps.join(', ') : '1–5'
// A basic terminal handles Backspace itself. Raw input can leave DEL in the answer.
const terminal = Boolean(stdin.isTTY && screen.isTTY && process.env.TERM !== 'dumb')
const color = terminal && !process.env.NO_COLOR
const paint = (seq, s) => color ? '\x1b[' + seq + 'm' + s + '\x1b[0m' : s
const title = s => paint('1;36', s)
const bold = s => paint('1', s)
const line = (s = '') => screen.write(s + '\n')
const section = (number, text) => line('\n' + title(number + '  ' + text))
const cancel = Symbol('cancel')
const control = /[\x00-\x1f\x7f]/
const rl = readline.createInterface({ input: stdin, output: screen, terminal, crlfDelay: Infinity })
const iterator = rl[Symbol.asyncIterator]()
let interrupted = false
rl.on('SIGINT', () => { interrupted = true; rl.close() })

async function ask(question, fallback = '') {
  const prompt = '  ' + bold(question) + (fallback ? ' [' + fallback + ']' : '') + '  ' + title('> ')
  rl.setPrompt(prompt)
  rl.prompt()
  const answer = (await iterator.next()).value
  if (!terminal) line()
  if (interrupted) throw cancel
  if (answer && control.test(answer)) throw Error('Enter plain text on one line.')
  if (answer === undefined || answer.trim() === '/quit') throw cancel
  return answer.trim() || fallback
}

async function choose(question, choices, previous, multi = false) {
  const selected = previous ?? []
  choices.forEach(([label, note], i) => {
    const tick = selected.includes(i) ? paint('32', '[x]') : '[ ]'
    line('  ' + (i + 1) + '  ' + (multi ? tick + ' ' : '') + bold(label) + (note ? '  ' + note : ''))
  })
  const initial = selected.length ? selected.map(n => n + 1).join(' ') : (multi ? 'none' : '')
  for (;;) {
    const raw = (await ask(question, initial)).toLowerCase()
    if (multi && raw === 'none') return []
    if (multi && raw === 'all') return choices.map((_, i) => i)
    const values = raw.split(/[,\s]+/)
    if ((multi || values.length === 1) && values.every(v => /^[1-9]$/.test(v) && Number(v) <= choices.length)) {
      return [...new Set(values.map(v => Number(v) - 1))].sort((a,b) => a-b)
    }
    line(multi ? '  Enter numbers separated by spaces, all or none.' : '  Choose one of the numbers shown.')
  }
}

const agents = [['Claude Code', ''], ['Codex', ''], ['Claude Code and Codex', '']]
const skills = [
  ['grill', 'Test a plan by talking through its decisions.'],
  ['retro', 'Review a session and learn from mistakes.'],
  ['maintain', 'Check the whole project for drift when you ask.']
]
const languages = [
  ['Python', 'uv'], ['TypeScript', 'npm'], ['Python and TypeScript', 'uv and npm'],
  ['Decide later', 'Install nothing now. CI will flag Python or TypeScript.'],
  ['Off', 'Disable all language tools and language detection.']
]
const later = 3
const off = 4
const features = [
  ['Format', 'Ruff', 'Prettier'], ['Lint', 'Ruff', 'ESLint'],
  ['Types', 'basedpyright', 'TypeScript'], ['Tests', 'pytest', 'Vitest']
]
const protections = [
  ['Pre-commit', 'Scan staged changes before each commit.'],
  ['Required checks', 'Require a PR and passing Check and Harness on ' + branch + '.'],
  ['Dependabot', 'Enable dependency alerts and security updates.']
]
const list = (items, selected) => selected.map(i => items[i][0]).join(', ') || 'None'
const langNames = [['python'], ['typescript'], ['python','typescript'], [], []]
const labels = {python: 'Python', typescript: 'TypeScript', claude: 'Claude Code', codex: 'Codex'}
const selectedAgents = () => [['claude'],['codex'],['claude','codex']][cfg.agents[0]]
const selectedLanguages = () => langNames[cfg.languages[0]]
const cfg = {
  name, purpose: description, skills: [], protections: [0, 1], boundaries: [], commit: false,
  doors: 'none', reviewers: {claude: 'session', codex: 'session'}
}
const display = (label, value) => line('  ' + label.padEnd(18) + value)

async function edit(n) {
  if (n === 1) {
    section('1', 'Project')
    cfg.name = await ask('Name', cfg.name)
    do { cfg.purpose = await ask('What does it do?', cfg.purpose) } while (!cfg.purpose)
  }
  if (n === 2) {
    section('2', 'Agents')
    line('  Both follow the same project rules and review process.')
    cfg.agents = await choose('Choose one', agents, cfg.agents)
  }
  if (n === 3) {
    section('3', 'Optional skills')
    line('  Implementation, review and writing instructions are included.')
    cfg.skills = await choose('Pick numbers, all or none', skills, cfg.skills, true)
  }
  if (n === 4) {
    section('4', 'Language and checks')
    cfg.languages = await choose('Choose one', languages, cfg.languages ?? [later])
    const lang = cfg.languages[0]
    cfg.boundaries = cfg.boundaries.filter(l => selectedLanguages().includes(l))
    if (lang === off || lang === later) {
      if (lang === off) cfg.features = []
      else if (!cfg.features?.length) cfg.features = [0, 1, 2, 3]
      cfg.commit = false
    } else {
      const options = features.map(([name, python, ts]) => [name, lang === 2 ? python + ' and ' + ts : (lang === 0 ? python : ts)])
      line('\n  Choose the checks to run in CI. Only selected tools are installed.')
      cfg.features = await choose('Pick numbers, all or none', options, cfg.features ?? [0, 1, 2, 3], true)
    }
    if (!cfg.features.length && !cfg.boundaries.length) cfg.commit = false
  }
  if (n === 5) {
    section('5', 'Protections')
    line('  Deselecting a GitHub option leaves its existing settings alone.')
    if (keepHook) {
      line('  Pre-commit stays active. Review core.hooksPath separately to change local hooks.')
      const current = cfg.protections.slice(1).map(i => i - 1)
      const github = await choose('GitHub options, all or none', protections.slice(1), current, true)
      cfg.protections = [0, ...github.map(i => i + 1)]
    } else {
      cfg.protections = await choose('Pick numbers, all or none', protections, cfg.protections, true)
    }
    if (!cfg.protections.includes(0)) cfg.commit = false
  }
}


async function advanced() {
  section('A', 'Advanced')
  const languages = selectedLanguages()
  if (fixed) line('  This preset keeps its existing language tools and checks.')
  else if (languages.length) {
    line('  Boundary checks keep imports within the rules you set.')
    const choices = languages.map(k => [labels[k], k === 'python' ? 'import-linter' : 'dependency-cruiser'])
    const defaults = cfg.boundaries.map(l => languages.indexOf(l))
    const indexes = await choose('Check boundaries for', choices, defaults, true)
    cfg.boundaries = indexes.map(i => languages[i])
    if (cfg.protections.includes(0) && (cfg.features.length || cfg.boundaries.length)) {
      for (;;) {
        const value = (await ask('Also run selected checks before each commit?', cfg.commit ? 'yes' : 'no')).toLowerCase()
        if (['y','yes','n','no'].includes(value)) {
          cfg.commit = value.startsWith('y')
          break
        }
        line('  Enter yes or no.')
      }
    }
  } else line('  Choose a language in step 4 to enable boundary checks.')
  line('  Standards and issue reviewers inherit your session settings.')
  line('  Enter session or a supported model:effort pair for each agent.')
  for (const agent of selectedAgents()) {
    for (;;) {
      const value = await ask(labels[agent], cfg.reviewers[agent])
      if (/^(session|(?!session:)[a-zA-Z0-9][a-zA-Z0-9._-]*:[a-z][a-z0-9_-]*)$/.test(value)) {
        cfg.reviewers[agent] = value
        break
      }
      line('  Use session or give both the model and effort.')
    }
  }
  line('  A one-way door is something a revert cannot undo, like sending an email.')
  cfg.doors = await ask('One-way doors, separated by semicolons', cfg.doors)
}

function plan() {
  const lang = selectedLanguages()
  const checks = ['format','lint','types','tests'].map((key,i) => [key, cfg.features.includes(i)])
  const flag = i => cfg.protections.includes(i) ? 'yes' : 'no'
  const agents = ['claude','codex','both'][cfg.agents[0]]
  return {
    name: cfg.name, description: cfg.purpose, agents,
    skills: cfg.skills.map(i => skills[i][0]).join(',') || 'none',
    requested_policy: fixed ? savedPolicy : JSON.stringify({languages: lang, features: Object.fromEntries(checks),
      commit: cfg.commit && Boolean(cfg.features.length || cfg.boundaries.length), boundaries: cfg.boundaries}),
    pre_commit: flag(0), required_checks: flag(1), dependabot: flag(2),
    one_way_doors: cfg.doors, auto_merge: 'no',
    ...Object.fromEntries(selectedAgents().map(agent => ['reviewer_' + agent, cfg.reviewers[agent]]))
  }
}

function restore() {
  const a = ['claude','codex','both'].indexOf(selected)
  const policy = fixed ? {languages: [savedPolicy], commit: false} : JSON.parse(savedPolicy)
  const prior = savedSkills === 'none' ? [] : savedSkills.split(',')
  const language = langNames.findIndex(group => group.length === policy.languages.length &&
    group.every(item => policy.languages.includes(item)))
  if (a < 0 || language < 0 || ![hook,rules,alerts].every(x => ['yes','no'].includes(x)) ||
      !prior.every(name => skills.some(([label]) => name === label))) throw Error('Unknown settings')
  cfg.agents = [a]
  cfg.skills = prior.map(name => skills.findIndex(([label]) => label === name))
  cfg.protections = [hook,rules,alerts].flatMap((value,i) => value === 'yes' ? [i] : [])
  cfg.features = ['format','lint','types','tests'].flatMap((key,i) => fixed || policy.features[key] ? [i] : [])
  cfg.languages = [language === later && !cfg.features.length ? off : language]
  cfg.boundaries = policy.boundaries || []
  cfg.commit = policy.commit
  cfg.doors = doors
  cfg.reviewers = {claude: claude || 'session', codex: codex || 'session'}
}

async function reviewAction() {
  const action = rerun ? 'apply' : 'install'
  for (;;) {
    const answer = (await ask('Enter ' + editable + ' or A to edit or yes to ' + action, 'no')).toLowerCase()
    if (['no', 'n'].includes(answer)) throw cancel
    if (['yes', 'y'].includes(answer)) return 'confirm'
    if (answer === 'a') return 'advanced'
    if (/^[1-5]$/.test(answer) && steps.includes(Number(answer))) return Number(answer)
    line('  Choose ' + editable + ', A, yes or no.')
  }
}

async function main() {
  const fields = [release, name, description, branch, doors, claude, codex]
  if ((!rerun && mode !== 'new') || !release || !name || !branch ||
      fields.some(value => control.test(value))) throw Error('Invalid setup arguments')
  if (rerun) restore()
  line(title('Project Harness') + '    ' + release)
  line('  ' + name + '   ' + branch + (rerun ? '   saved choices' : '   empty clone'))
  line('  Enter keeps a bracketed answer. Type /quit to cancel.')
  if (!rerun) {
    for (let i = 1; i <= 5; i++) await edit(i)
  }
  for (;;) {
    section('6', 'Review your choices')
    display('1  Project', cfg.name)
    display('', cfg.purpose)
    display('2  Agents', list(agents, cfg.agents))
    display(rerun ? '   Saved skills' : '3  Extra skills', list(skills, cfg.skills))
    if (rerun) line('  Review skill changes separately.')
    if (fixed) display('   Language', labels[savedPolicy] + ' (fixed preset)')
    else display('4  Language', list(languages, cfg.languages))
    display('   Checks', list(features, cfg.features))
    display('5  Protections', list(protections, cfg.protections))
    display('A  Advanced', fixed ? 'Reviewers and one-way doors' :
      'Boundaries ' + (cfg.boundaries.map(l => labels[l]).join(', ') || 'off'))
    display('   Reviewers', selectedAgents().map(agent => labels[agent] + ' ' + cfg.reviewers[agent]).join(', '))
    display('   One-way doors', cfg.doors || 'Keep docs/agents/one-way-doors.md')
    if (fixed) {
      display('   Run checks', cfg.protections.includes(0) ? 'Format before commits, all checks in CI' : 'In CI')
    } else if (cfg.features.length || cfg.boundaries.length) {
      display('   Run checks', cfg.commit ? 'Before commits and in CI' : 'In CI')
      if (selectedLanguages().length) line('  Setup will download the selected tools and their dependencies.')
      else {
        line('  No language tools will be installed now.')
        line('  CI will fail when it detects Python or TypeScript application files.')
        line('  Rerun setup to configure checks or choose Off in step 4 to disable all language tools.')
      }
    }
    line()
    if (cfg.protections.includes(1)) {
      line('  Branch rules require a PR with passing Check and Harness.')
      line('  They also block force pushes and deletion of ' + branch + '.')
      line('  In public repositories, setup adds an Actions policy if needed so harness.yml runs only on pull_request_target.')
    }
    line('  Agent hooks can block merge commands and edits to protected files.')
    line('  As owner, check hook trust and verify enforcement in each agent after setup.')
    if (selectedAgents().includes('codex')) line('  Supervise Codex until enforcement is verified.')
    if (rerun) line('\n  Setup will apply your settings and leave file changes for review.')
    else line('\n  Setup will push one commit to origin/' + branch + ' and wait for Check.')
    const action = await reviewAction()
    if (action === 'confirm') break
    if (action === 'advanced') await advanced()
    else await edit(action)
  }
  for (const [key,value] of Object.entries(plan())) process.stdout.write(key + '=' + value + '\n')
}

main().catch(e => {
  if (e === cancel) {
    line('\n  Cancelled. No changes made.')
    process.exitCode = 2
  } else {
    line('\n  Cannot read your choices. Check the input and try again.')
    process.exitCode = 1
  }
}).finally(() => rl.close())
