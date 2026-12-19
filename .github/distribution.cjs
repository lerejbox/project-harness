'use strict'
// Build the release in a private directory. Never run this over a user's checkout.
const fs = require('node:fs')
const path = require('node:path')
const {createHash} = require('node:crypto')
const {validate} = require('./harness-settings.cjs')
const {physical} = require('./package.cjs')
const read = file => fs.readFileSync(file, 'utf8')
const skip = /(?:\.test(?:\.|$)|^\.github\/(?:guardrail-tests|bug-review-\d+\.txt|offline\.sh|distribution\.cjs|setup-wizard\.cjs)|^scripts\/scan-fixture\.sh|^README\.md$)/
const local = new Set(['AGENTS.md','CODING_STANDARDS.md','.gitignore','.gitattributes','.claude/.gitignore'])
function destination(file) {
  if (file === '.github/package.cjs') return '.harness/package.cjs'
  if (file === 'REVIEW.md') return '.harness/reviewers/REVIEW.md'
  if (file.startsWith('docs/agents/')) return file.replace('docs/agents/', '.harness/guides/')
  if (file.startsWith('scripts/')) return '.harness/'+file
  if (file.startsWith('.githooks/')) return file.replace('.githooks/', '.harness/hooks/')
  if (/^\.github\/(?:[^/]+\.cjs|review-(?:declaration(?:\.json)?|pass|json)|onboarding\.sh)$/.test(file))
    return file.replace('.github/', '.harness/lib/')
  return file
}

function build(index, config, release, commit, source) {
  const cfg = validate(JSON.parse(config))
  const files = new Map()
  const modes = {}
  for (const line of read(index).trimEnd().split('\n')) {
    const [entry,file] = line.split('\t')
    if (!/^100(644|755) /.test(entry) || !/^[\w./-]+$/.test(file)) throw Error('Unsupported release entry '+file)
    if (skip.test(file) || !(local.has(file) || /^(?:\.(?:github|claude|agents|codex|githooks)\/|scripts\/|docs\/agents\/|REVIEW\.md$|CLAUDE\.md$)/.test(file))) continue
    modes[file] = entry.split(' ')[0]
    const data = read(file)
    if (data.includes('\u0000') || data.includes('\ufffd')) throw Error('Expected a text file at '+file)
    files.set(file,data)
  }
  files.set('.github/harness-version',commit+'\n')
  files.set('.github/harness-choices','source='+source+'\nrelease='+release+'\n')
  files.set('AGENTS.md',files.get('AGENTS.md')
    .replace(/^.*\{One sentence:.*\}\n/m,'').replace(/^\{Add only.*\}\n/m,'')
    .replace(/^- \*\*Development base\*\*.*$/m,'- Base issue branches and PRs on dev. Promote dev to main by PR.')
    .replace('## Working agreements','## Working agreements\n\n- Keep project lessons here, in CODING_STANDARDS.md or in project docs. Read [project standards](CODING_STANDARDS.md) before implementing or reviewing changes. Leave .harness and shipped skills to the updater.'))
  for (const file of ['.githooks/pre-commit','scripts/check']) {
    if (!/^fail=0$/m.test(files.get(file))) throw Error('Missing check insertion point in '+file)
  }
  files.set('.githooks/pre-commit',files.get('.githooks/pre-commit').replace(/^fail=0$/m,
    'fail=0\nnode .harness/package.cjs verify --staged || exit 1\n'+
    'hook=$(node -p \'require("./.github/harness-settings.cjs").load().cfg.commitHook\') || exit 1\n'+
    '[ "$hook" = true ] || exit 0\nnode .github/auto-checks.cjs commit || fail=1'))
  files.set('.githooks/pre-push',read('.githooks/pre-push'))
  modes['.githooks/pre-push']='100755'
  files.set('scripts/check', files.get('scripts/check').replace(/^fail=0$/m,
    'fail=0\nnode .harness/package.cjs verify || exit 1'))
  files.set('.github/harness-paths',files.get('.github/harness-paths')+
    '\n.harness/\ndocs/one-way-doors.md\n.gitleaks.toml\n.gitleaksignore\n.semgrepignore\n.lycheeignore\nlychee.toml\n')
  const locked = new Set(['.harness/**','.github/harness.cjs'])
  for (const file of files.keys()) {
    const skill = file.match(/^(\.(?:agents|claude)\/skills\/[^/]+)\//)
    if (skill) locked.add(skill[1]+'/**')
    else if (destination(file) === file && !local.has(file)) locked.add(file)
  }
  const settings = JSON.parse(files.get('.github/installed-settings.json'))
  if (!files.get('.github/guardrail').includes('const installed = false')) throw Error('Missing installation flag')
  const policy = files.get('.github/guardrail')
  if (!/const enforcement = \[\n[^\]]+\n\]/.test(policy)) throw Error('Unsupported guardrail format')
  settings.permissions.deny = [...new Set([...settings.permissions.deny,...Array.from(locked,f=>'Edit(**/'+f+')')])]
  files.set('.claude/settings.json',JSON.stringify(settings,null,2)+'\n')
  files.set('.github/guardrail',policy.replace('const enforcement = [','const enforcement = [\n  ...'+JSON.stringify([...locked])+',')
    .replace('const installed = false','const installed = true'))
  const paths = new Map([...files.keys()].map(file=>[file,destination(file)]))
  const output = new Map()
  for (const [file,data] of files) {
    let body = data
    if (!['.github/guardrail','.claude/settings.json','.github/package.cjs'].includes(file)) {
      body = body.replaceAll('docs/agents/one-way-doors.md','docs/one-way-doors.md')
        .replaceAll('docs/agents/', '.harness/guides/').replaceAll('REVIEW.md','.harness/reviewers/REVIEW.md')
        .replaceAll('.githooks','.harness/hooks')
        .replaceAll('.github/disabled-skills/', '.harness/disabled-skills/')
        .replaceAll('$(dirname "$0")/../.github','$(dirname "$0")/../lib')
        .replace(/(?<!\.\.\/|\.harness\/)\bscripts\//g,'.harness/scripts/')
        .replace(/\.github\/[\w.-]+/g,name=>paths.get(name) || name)
      if (file === '.github/door-snapshot.cjs') body = body.replaceAll("join(__dirname, 'harness-", "join(__dirname, '../../.github/harness-")
      if (file === '.github/harness.cjs') body = body.replaceAll('.harness/lib/harness.cjs','.github/harness.cjs')
      if (file.endsWith('/retro/SKILL.md')) body += '\nFor approved changes, put project lessons in AGENTS.md, CODING_STANDARDS.md, project docs or a project-owned skill. Leave shipped skills and .harness unchanged.\n'
    }
    const dest = destination(file)
    output.set(dest,{body,mode:modes[file] || '100644'})
  }
  output.set('.harness/lib/package.json',{body:files.get('.github/package.json'),mode:'100644'})
  output.set('.github/harness.cjs',{body:"require('../.harness/lib/harness.cjs')\n",mode:'100644'})
  const manifest = {format:1,source,release,commit,files:{}}
  for (const [name,{body,mode}] of output) {
    if (!local.has(name)) manifest.files[name]={mode,sha256:createHash('sha256').update(body).digest('hex')}
  }
  output.set('.harness/manifest.json',{body:JSON.stringify(manifest,null,2)+'\n',mode:'100644'})
  const entries = []
  for (const [name,{body,mode}] of output) {
    const file = physical(name,cfg)
    fs.mkdirSync(path.dirname(file),{recursive:true})
    fs.writeFileSync(file,body)
    if (mode === '100755') fs.chmodSync(file,0o755)
    entries.push(mode+' - 0\t'+file+'\n')
  }
  fs.writeFileSync(index,entries.join(''))
}
if (require.main === module) build(process.argv[2],read('.github/harness-config.json'),...process.argv.slice(3))
module.exports = {build}
