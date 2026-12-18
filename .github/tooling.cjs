'use strict'
const catalogue = {
  python: {
    source: /\.pyi?$/i, test: /(^|\/)(test_[^/]+|[^/]+_test)\.py$/i,
    format: [['ruff'], 'ruff.toml'],
    lint: [['ruff'], 'ruff.toml'],
    types: [['basedpyright'], 'pyrightconfig.json'],
    tests: [['pytest'], 'pyproject.toml']
  },
  typescript: {
    source: /\.(?:[mc]?ts|tsx)$/i, test: /\.(?:spec|test)\.(?:[mc]?ts|tsx)$/i,
    format: [['prettier'], '.prettierrc.json'],
    lint: [['eslint','@eslint/js','typescript-eslint','typescript'], 'eslint.config.js'],
    types: [['typescript'], 'tsconfig.json'],
    tests: [['vitest'], 'package.json']
  }
}
const features = ['format','lint','types','tests']
const unique = values => [...new Set(values)]
function plan(c) {
  if (!c || Object.keys(c).length !== 3 || typeof c.commit !== 'boolean' ||
      !Array.isArray(c.languages) || unique(c.languages).length !== c.languages.length ||
      !c.languages.every(l => typeof l === 'string' && Object.hasOwn(catalogue,l)) ||
      !c.features || Object.keys(c.features).length !== features.length ||
      !features.every(k => typeof c.features[k] === 'boolean'))
    throw Error('Restore complete tooling choices with explicit feature flags.')
  const checks = features.filter(k => c.features[k])
  const result = {}
  if (checks.length) for (const lang of c.languages) {
    const tools = checks.map(k => catalogue[lang][k])
    result[lang] = {packages: unique(tools.flatMap(t => t[0])), configs: unique(tools.map(t => t[1])), checks}
  }
  return result
}
module.exports = {plan}

const {execFileSync} = require('node:child_process')
function snapshot(dir, stage) {
  if (!['commit','ci'].includes(stage)) throw Error('Choose commit or ci.')
  function git(...args) {
    try { return execFileSync('git',args,{cwd:dir,encoding:'utf8',stdio:'pipe',maxBuffer:32*1024*1024}) }
    catch { throw Error('Cannot inspect '+stage+' snapshot. Restore tracked tooling choices and harness paths.') }
  }
  const index = stage === 'commit'
  const revision = index ? '' : git('rev-parse','--verify','HEAD').trim()
  const read = file => git('show',revision+':'+file)
  let choices
  try { choices = JSON.parse(read('.github/tooling.json')) }
  catch { throw Error('Restore .github/tooling.json in the '+stage+' snapshot.') }
  const planned = plan(choices)
  const enabled = features.filter(k => choices.features[k])
  if ((index && !choices.commit) || !enabled.length) return {}
  const list = index ? git('ls-files','-z','--cached') : git('ls-tree','-rz','--name-only',revision)
  const rules = read('.github/harness-paths').split(/\r?\n/).filter(r => r && !r.startsWith('#'))
  const files = {python:[],typescript:[]}
  const unsupported = new Set()
  for (const file of list.split('\0').filter(Boolean)) {
    if (rules.some(rule => {
      if (rule.endsWith('/')) return ('/'+file).includes('/'+rule)
      const star = rule.indexOf('/*.')
      if (star < 0) return ('/'+file).endsWith('/'+rule)
      const suffix = rule.slice(star+2)
      return ('/'+path.posix.dirname(file)).endsWith('/'+rule.slice(0,star)) &&
        path.posix.basename(file).length > suffix.length && file.endsWith(suffix)
    })) continue
    if (/(^|\/)(vendor|vendored|third_party|node_modules|dist|coverage|generated|__generated__|\.venv)\/|\.generated\./i.test(file)) continue
    const lang = Object.keys(catalogue).find(l => catalogue[l].source.test(file))
    if (lang) files[lang].push(file)
    else if (/\.(?:[mc]?js|jsx|go|rs|rb|php|java|swift|kt|cs|cpp|c|h|scala|vue|svelte)$/i.test(file))
      unsupported.add(file.split('.').pop().toLowerCase())
  }
  const jobs = []
  for (const [lang,paths] of Object.entries(files)) {
    if (!paths.length && !planned[lang]) continue
    if (!planned[lang]) throw Error('Configure '+lang+' for '+enabled.join(', ')+' or review the saved opt-outs.')
    for (const feature of enabled) jobs.push({lang,feature,paths})
  }
  return {jobs,unsupported:[...unsupported],read,git,revision}
}
class CheckFailed extends Error {}
function check(dir,stage,run) {
  const {jobs=[],unsupported=[],read,git,revision} = snapshot(dir,stage)
  for (const {lang,feature,paths} of jobs) {
    const label = lang+' '+feature
    const [packages,config] = catalogue[lang][feature]
    const files = feature === 'tests' ? paths.filter(f => catalogue[lang].test.test(f)) : paths
    const manifests = lang === 'python' ? ['pyproject.toml','uv.lock'] : ['package.json','package-lock.json']
    for (const name of unique([config,...manifests])) {
      try {
        const text = read(name).trim()
        if (!text) throw Error()
        if (name.endsWith('.json')) {
          const parsed = JSON.parse(text)
          if (!parsed || Array.isArray(parsed) || typeof parsed !== 'object') throw Error()
        }
      } catch { throw Error(label+': restore valid '+name+' in the '+stage+' snapshot.') }
    }
    if (paths.length && !files.length) throw Error(label+': add a discoverable test file.')
    const args = revision ? [revision] : []
    if (git('--literal-pathspecs','diff','--name-only','-z',...args,'--',...paths,config,...manifests))
      throw Error(label+': resolve unstaged or mismatched inputs before checking.')
    let result
    try { result = run({lang,feature,packages,config,files}) }
    catch (error) {
      if (!(error instanceof CheckFailed)) throw Error(label+': execution unavailable. Check local dependencies and settings.')
      result = {packages,exit:1}
    }
    if (!Array.isArray(result?.packages) || packages.some(p => !result.packages.includes(p)))
      throw Error(label+': missing or mismatched dependency. Restore the locked environment.')
    if (result.exit !== 0) throw Error(label+': execution failed. Run the selected check locally.')
    if (!Array.isArray(result.files) || files.some(f => !result.files.includes(f)))
      throw Error(label+': incomplete file coverage. Check include and ignore rules.')
  }
  return unsupported
}
module.exports.check = check

// Run installed tools only. Never resolve a missing tool through a package manager.
const fs = require('node:fs')
const path = require('node:path')
const {spawnSync} = require('node:child_process')
function local({lang,feature,packages,config,files}) {
  const py = lang === 'python'
  const venv = process.platform === 'win32' ? '.venv/Scripts/python.exe' : '.venv/bin/python'
  const json = file => JSON.parse(fs.readFileSync(file,'utf8'))
  const installed = packages.filter(pkg => {
    try {
      if (py) {
        const query = [
          'import importlib.metadata as m, json, sys, tomllib, re',
          'name = sys.argv[1]',
          'with open("pyproject.toml","rb") as f: dev = tomllib.load(f)["dependency-groups"]["dev"]',
          'if not any(re.match(r"[a-zA-Z0-9_.-]+",d)[0].lower()==name for d in dev if isinstance(d,str)): sys.exit(1)',
          'with open("uv.lock","rb") as f: entries = tomllib.load(f)["package"]',
          'print(json.dumps([m.version(name),[p["version"] for p in entries if p["name"]==name]]))'
        ].join('\n')
        const result = spawnSync(venv,['-I','-c',query,pkg],{encoding:'utf8',timeout:30000})
        if (result.status!==0) return false
        const [version,locked] = JSON.parse(result.stdout)
        return Array.isArray(locked) && locked.includes(version)
      }
      const root = 'node_modules/'+pkg
      const entry = json(root+'/package.json')
      const locked = json('package-lock.json').packages?.[root]?.version
      return Object.hasOwn(json('package.json').devDependencies || {},pkg) &&
        entry.name === pkg && typeof locked === 'string' && locked.length > 0 && entry.version === locked
    } catch { return false }
  })
  if (installed.length !== packages.length) return {packages:installed}
  const pkg = packages[0]
  let cmd = [venv,'-I','-m',pkg]
  if (!py) {
    const root = 'node_modules/'+pkg
    const bin = json(root+'/package.json').bin
    cmd = [process.execPath,path.resolve(root,typeof bin === 'string' ? bin : bin[pkg === 'typescript' ? 'tsc' : pkg])]
  }
  function invoke(...args) {
    const p = spawnSync(cmd[0],[...cmd.slice(1),...args],{encoding:'utf8',timeout:120000,maxBuffer:16*1024*1024})
    if (p.error || p.status === null) throw Error()
    if (p.status !== 0) throw new CheckFailed()
    return p.stdout
  }
  if (!files.length && pkg === 'ruff') {
    invoke(feature === 'format' ? 'format' : 'check','--config',config,
      ...(feature === 'format' ? ['--check'] : []),'--stdin-filename','empty.py','-')
    return {packages:installed,files:[],exit:0}
  }
  if (!files.length && pkg !== 'typescript') {
    invoke('--version')
    return {packages:installed,files:[],exit:0}
  }
  const inputs = files.map(f => './'+f)
  const reported = lines => lines.filter(Boolean).map(f => path.relative('.',f).split(path.sep).join('/'))
  let covered = files
  if (py && feature === 'tests') {
    const collected = invoke('--collect-only','-q',...inputs)
    covered = reported(collected.split(/\r?\n/).filter(l => l.includes('::')).map(l => l.split('::')[0]))
    invoke('-q',...inputs)
  } else if (py && feature === 'types') {
    const report = JSON.parse(invoke('--project',config,'--outputjson',...inputs))
    if (report.summary?.filesAnalyzed !== files.length) covered = []
  } else if (py && feature === 'format') {
    covered = files.filter(file => /^1 file already formatted$/m.test(
      invoke('format','--config',config,'--check','./'+file)))
  } else if (py) {
    covered = reported(invoke('check','--config',config,'--show-files',...inputs).split(/\r?\n/))
    invoke('check','--config',config,...inputs)
  } else if (feature === 'types') {
    // Preserve compiler options but give tsc only the roots from this Git snapshot.
    const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'check-ts-'))
    try {
      const project = path.join(tmp,'tsconfig.json')
      fs.writeFileSync(project, JSON.stringify({
        extends:path.resolve(config), include:[], files:files.map(f=>path.resolve(f))
      }))
      covered = reported(invoke('--project',project,'--noEmit','--listFiles').split(/\r?\n/))
    } finally {
      fs.rmSync(tmp,{recursive:true,force:true})
    }
  } else if (feature === 'lint') {
    const rows = JSON.parse(invoke('--config',config,'--format','json','--max-warnings','0',...inputs))
    covered = reported(rows.map(row => row.filePath))
  } else if (feature === 'format') {
    covered = files.filter(f => JSON.parse(invoke('--file-info','./'+f)).ignored === false)
    invoke('--config',config,'--check',...inputs)
  } else {
    const report = JSON.parse(invoke('run','--reporter=json',...inputs))
    covered = reported(report.testResults.filter(r => r.status === 'passed' && r.assertionResults.some(a => a.status === 'passed')).map(r => r.name))
  }
  return {packages:installed,files:covered,exit:0}
}
if (require.main === module) {
  try {
    const stage = process.argv[2]
    if (stage === 'plan') {
      let c
      try { c = JSON.parse(fs.readFileSync(0,'utf8')) } catch { throw Error('Invalid tooling choices.') }
      console.log(JSON.stringify(plan(c)))
    } else {
      for (const ext of check(process.cwd(),stage,local))
        console.error('tooling: unsupported application extension .'+ext)
    }
  } catch (err) {
    console.error('tooling: '+err.message)
    process.exitCode = 1
  }
}
