'use strict'
const knownCycles = '.dependency-cruiser-known-violations.json'
const projectRules = '.dependency-cruiser-rules.json'
const catalogue = {
  python: {
    source: /\.pyi?$/i, test: /(^|\/)(test_[^/]+|[^/]+_test)\.py$/i,
    boundaries: [['import-linter'], '.importlinter'],
    format: [['ruff'], 'ruff.toml'],
    lint: [['ruff'], 'ruff.toml'],
    types: [['basedpyright'], 'pyrightconfig.json'],
    tests: [['pytest'], 'pyproject.toml']
  },
  typescript: {
    source: /\.(?:[mc]?ts|tsx)$/i, test: /\.(?:spec|test)\.(?:[mc]?ts|tsx)$/i,
    boundaries: [['dependency-cruiser','typescript'], '.dependency-cruiser.cjs', knownCycles, projectRules],
    format: [['prettier'], '.prettierrc.json'],
    lint: [['eslint','@eslint/js','typescript-eslint','typescript'], 'eslint.config.js'],
    types: [['typescript'], 'tsconfig.json'],
    tests: [['vitest'], 'package.json']
  }
}
const features = ['format','lint','types','tests']
const unique = values => [...new Set(values)]
function plan(c) {
  const boundaries = c?.boundaries === undefined ? [] : c.boundaries
  if (!c || Object.keys(c).some(k => !['languages','commit','features','boundaries'].includes(k)) || typeof c.commit !== 'boolean' ||
      !Array.isArray(c.languages) || unique(c.languages).length !== c.languages.length ||
      !c.languages.every(l => typeof l === 'string' && Object.hasOwn(catalogue,l)) ||
      !Array.isArray(boundaries) || unique(boundaries).length !== boundaries.length ||
      !boundaries.every(l => c.languages.includes(l)) ||
      !c.features || Object.keys(c.features).length !== features.length ||
      !features.every(k => typeof c.features[k] === 'boolean'))
    throw Error('Restore complete tooling choices with explicit feature flags.')
  const result = {}
  for (const lang of c.languages) {
    const checks = features.filter(k => c.features[k])
    if (boundaries.includes(lang)) checks.push('boundaries')
    if (!checks.length) continue
    const tools = checks.map(k => catalogue[lang][k])
    result[lang] = {packages: unique(tools.flatMap(t => t[0])), configs: unique(tools.flatMap(t => t.slice(1))), checks}
  }
  return result
}
// Projects can add forbidden imports. Keep the mandatory rule and options in the release.
function validRules(text) {
  const names=new Set(['no-cycles'])
  function matcher(object,keys) {
    const [key,...rest]=Object.keys(object)
    if (!keys.includes(key) || rest.length || typeof object[key]!=='string' || !object[key].trim()) return false
    // nosemgrep: javascript.lang.security.audit.detect-non-literal-regexp.detect-non-literal-regexp
    new RegExp(object[key]) // Syntax validation only. This validator never matches a string against the expression.
    return true
  }
  try {
    const rules=JSON.parse(text)
    return Array.isArray(rules) && rules.every(rule=>{
      if (typeof rule.name!=='string' || !rule.name.trim() || names.has(rule.name)) return false
      names.add(rule.name)
      return Object.keys(rule).length===4 && rule.severity==='error' &&
        matcher(rule.from,['path','pathNot']) && matcher(rule.to,['path'])
    })
  } catch { return false }
}
function pythonRoot(text) {
  return /^root_package[ \t]*=[ \t]*([A-Za-z_]\w*)[ \t]*\r?$/m.exec(text)?.[1]
}
const excluded = /(^|\/)(vendor|vendored|build|venv|\.tox|\.next|third_party|node_modules|dist|coverage|generated|__generated__|\.venv)\/|\.generated\./i
function initialPythonPackage(dir) {
  const roots=fs.readdirSync(dir,{withFileTypes:true}).filter(entry=>
    entry.isDirectory() && /^[A-Za-z_]\w*$/.test(entry.name) && entry.name!=='tests' &&
    !excluded.test(entry.name+'/') &&
    fs.lstatSync(path.join(dir,entry.name,'__init__.py'),{throwIfNoEntry:false})?.isFile())
  // Coverage still checks every application file against this starting choice.
  return roots.length===1 ? roots[0].name : 'app'
}
module.exports = {plan,knownCycles,projectRules,validRules,pythonRoot,initialPythonPackage}

const {execFileSync} = require('node:child_process')
const cycleFailure = config => 'cannot prove the cycle rule. Check '+config+' and locked dependencies.'
function inventory(dir,list,rules,working) {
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
    if (working && !fs.existsSync(path.join(dir,file))) continue
    if (excluded.test(file)) continue
    const lang = Object.keys(catalogue).find(l => catalogue[l].source.test(file))
    if (lang) files[lang].push(file)
    else if (/\.(?:[mc]?js|jsx|go|rs|rb|php|java|swift|kt|cs|cpp|c|h|scala|vue|svelte)$/i.test(file))
      unsupported.add(file.split('.').pop().toLowerCase())
  }
  return {files,unsupported}
}
function snapshot(dir, stage, proposed) {
  const boundariesOnly = stage === 'boundaries'
  const working = boundariesOnly || stage === 'prove' || stage === 'verify'
  if (!working && !['commit','ci'].includes(stage)) throw Error('Choose commit, ci, verify, boundaries or prove.')
  function git(...args) {
    try { return execFileSync('git',args,{cwd:dir,encoding:'utf8',stdio:'pipe',maxBuffer:32*1024*1024}) }
    catch { throw Error('Cannot inspect '+stage+' snapshot. Restore tracked tooling choices and harness paths.') }
  }
  const index = stage === 'commit'
  const revision = index || working ? '' : git('rev-parse','--verify','HEAD').trim()
  const read = file => working ? fs.readFileSync(path.join(dir,file),'utf8') : git('show',revision+':'+file)
  let choices
  try { choices = proposed ?? JSON.parse(read('.github/tooling.json')) }
  catch { throw Error('Restore .github/tooling.json in the '+stage+' snapshot.') }
  const planned = plan(choices)
  if (stage === 'prove') {
    for (const [lang,{checks}] of Object.entries(planned)) {
      if (!checks.includes('boundaries')) continue
      const [packages,config]=catalogue[lang].boundaries
      try {
        if (local({lang,feature:'boundaries',packages,config,files:[]}).exit!==0) throw Error()
      } catch { throw Error(lang+': '+cycleFailure(config)) }
    }
    return {}
  }
  const enabled = boundariesOnly ? [] : features.filter(k => choices.features[k])
  if ((index && !choices.commit) || (!enabled.length && !choices.boundaries?.length)) return {}
  const list = working ? git('ls-files','-z','--cached','--others','--exclude-standard') : index ? git('ls-files','-z','--cached') : git('ls-tree','-rz','--name-only',revision)
  const rules = read('.github/harness-paths').split(/\r?\n/).filter(r => r && !r.startsWith('#'))
  // Setup registers the new configurations only after their checks pass.
  if (proposed) rules.push(...Object.values(planned).flatMap(entry => entry.configs))
  for (const lang of choices.boundaries || []) {
    for (const file of catalogue[lang].boundaries.slice(1))
      if (!rules.includes(file)) throw Error(lang+': register '+file+' in harness-paths.')
  }
  const {files,unsupported} = inventory(dir,list,rules,working)
  const jobs = []
  for (const [lang,paths] of Object.entries(files)) {
    if (boundariesOnly && !choices.boundaries.includes(lang)) continue
    if ((!paths.length || !enabled.length) && !planned[lang]) continue
    if (!planned[lang]) throw Error('Configure '+lang+' for '+enabled.join(', ')+' or review the saved opt-outs.')
    for (const feature of boundariesOnly ? ['boundaries'] : planned[lang].checks) jobs.push({lang,feature,paths})
  }
  return {jobs,unsupported:boundariesOnly ? [] : [...unsupported],read,git,revision}
}
class CheckFailed extends Error {}
const tooLong = error => ['E2BIG','ENAMETOOLONG'].includes(error?.code)
// Leave room for quoting, executable paths and fixed arguments on Windows.
function* batches(paths) {
  let batch = [], size = 0
  for (const file of paths) {
    const cost = file.length + 3
    if (batch.length && size + cost > 12000) {
      yield batch
      batch = []
      size = 0
    }
    batch.push(file)
    size += cost
  }
  if (batch.length) yield batch
}
function check(dir,stage,run,proposed) {
  const {jobs=[],unsupported=[],read,git,revision} = snapshot(dir,stage,proposed)
  for (const {lang,feature,paths} of jobs) {
    const label = lang+' '+feature
    const [packages,config,...extras] = catalogue[lang][feature]
    let files = feature === 'tests' ? paths.filter(f => catalogue[lang].test.test(f)) : paths
    const manifests = lang === 'python' ? ['pyproject.toml','uv.lock'] : ['package.json','package-lock.json']
    for (const name of unique([config,...extras,...manifests])) {
      try {
        const text = read(name).trim()
        if (!text) throw Error()
        if (lang === 'python' && feature === 'boundaries' && name === config && pythonRoot(text) !== 'tests')
          files = paths.filter(f => !f.startsWith('tests/'))
        if (name===projectRules) {
          if (!validRules(text)) throw Error()
        } else if (extras.includes(name)) {
          if (!Array.isArray(JSON.parse(text))) throw Error()
        } else if (name.endsWith('.json')) {
          const parsed = JSON.parse(text)
          if (!parsed || Array.isArray(parsed) || typeof parsed !== 'object') throw Error()
        }
      } catch { throw Error(label+': restore valid '+name+' in the '+stage+' snapshot.') }
    }
    if (feature === 'tests' && paths.length && !files.length) throw Error(label+': add a discoverable test file.')
    const args = revision ? [revision] : []
    if (stage === 'commit' || stage === 'ci') {
      const inputs = [...paths,config,...extras,...manifests]
      for (const batch of batches(inputs)) {
        if (git('--literal-pathspecs','diff','--name-only','-z',...args,'--',...batch))
          throw Error(label+': resolve unstaged or mismatched inputs before checking.')
      }
    }
    let result
    try { result = run({lang,feature,packages,config,files}) }
    catch (error) {
      if (tooLong(error)) throw Error(label+': command line too long. Run the complete check on a system with a larger argument limit.')
      if (!(error instanceof CheckFailed)) throw Error(label+': execution unavailable. Check local dependencies and settings.')
      if (error.message) throw Error(label+': '+error.message)
      result = {packages,exit:1}
    }
    if (!Array.isArray(result?.packages) || packages.some(p => !result.packages.includes(p)))
      throw Error(label+': missing or mismatched dependency. Restore the locked environment.')
    if (result.exit !== 0) throw Error(label+': execution failed. Run the selected check locally.')
    if (!Array.isArray(result.files) || files.some(f => !result.files.includes(f))) {
      const hint=lang==='python' && feature==='boundaries'
        ? 'Use .py files under one top-level package with __init__.py in every package directory. Match root_package and ancestors in .importlinter. Flat scripts, namespace packages, .pyi files and multiple roots are unsupported.'
        : 'Check include and ignore rules.'
      throw Error(label+': incomplete file coverage. '+hint)
    }
  }
  return unsupported
}
module.exports = {...module.exports,check,inventory,catalogue,batches,local}

// Run installed tools only. Never resolve a missing tool through a package manager.
const fs = require('node:fs')
const path = require('node:path')
const {spawnSync} = require('node:child_process')
// A startup error cannot prove a rule. Exercise both directions outside the project.
function proveCycle(py,cmd,config) {
  const cwd=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'cycle-'))
  try {
    const put=(file,text)=>fs.writeFileSync(path.join(cwd,file),text)
    let second='b.ts'
    if (py) {
      // The probe contains only two siblings. Project rules and exceptions
      // belong to the actual package check.
      const ignores=/^ignore_imports[ \t]*=.*(?:\r?\n[ \t]+.*)*\r?\n?/m
      const cycle=fs.readFileSync(config,'utf8').split(/^\[importlinter:contract:(?!cycles\])/m)[0]
      const root=pythonRoot(cycle)
      if (!root) throw Error()
      put(config,cycle.replace(ignores,''))
      fs.mkdirSync(path.join(cwd,root))
      second=root+'/b.py'
      put(root+'/__init__.py','')
      put(root+'/a.py','from . import b\n')
    } else {
      fs.copyFileSync(config,path.join(cwd,config))
      put(projectRules,'[]\n')
      put('a.ts','import "./b"\n')
    }
    const args=py ? ['--no-cache','--config',config] :
      ['--config',config,'--output-type','json','--no-ignore-known','a.ts','b.ts']
    for (const broken of [false,true]) {
      put(second,broken ? (py?'from . import a\n':'import "./a"\n') : '')
      const {status,stdout}=spawnSync(cmd[0],[...cmd.slice(1),...args],{cwd,encoding:'utf8',timeout:30000})
      // dependency-cruiser can exit 0 with violations in its JSON report.
      if (status===null || (broken ? py && status===0 : status!==0)) throw Error()
      if (py) {
        if (!stdout.includes('No sibling cycles '+(broken?'BROKEN':'KEPT'))) throw Error()
      } else {
        const {modules,summary}=JSON.parse(stdout)
        if (!['a.ts','b.ts'].every(f=>modules.some(m=>m.source===f)) ||
            (broken ? !(summary.error>0 && summary.violations.some(v=>v.rule.name==='no-cycles')) : summary.error!==0))
          throw Error()
      }
    }
  } finally { fs.rmSync(cwd,{recursive:true,force:true}) }
}
function local({lang,feature,packages,config,files},environment) {
  const py = lang === 'python'
  const venv = environment?.python ?? (process.platform === 'win32' ? '.venv/Scripts/python.exe' : '.venv/bin/python')
  const json = file => JSON.parse(fs.readFileSync(file,'utf8'))
  const installed = environment ? packages : packages.filter(pkg => {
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
    const root = path.join(environment?.modules || 'node_modules',pkg)
    const bin = json(root+'/package.json').bin
    cmd = [process.execPath,path.resolve(root,typeof bin === 'string' ? bin : bin[pkg === 'typescript' ? 'tsc' : pkg])]
  }
  if (feature === 'boundaries') {
    if (py) cmd = [path.resolve(path.dirname(venv),process.platform==='win32'?'lint-imports.exe':'lint-imports')]
    // Unlike Import Linter, a clean dependency-cruiser report does not say
    // whether the mandatory cycle rule ran.
    if (!py || !files.length) {
      try { proveCycle(py,cmd,config) }
      catch { throw new CheckFailed(cycleFailure(config)) }
    }
    const args = py ? ['--no-cache','--config',config] :
      ['--config',config,'--output-type','json','--ignore-known',knownCycles]
    if (!files.length) return {packages:installed,files:[],exit:0}
    if (py) {
      const root=pythonRoot(fs.readFileSync(config,'utf8'))
      const inputs=new Set(files)
      for (const file of files) {
        const parts=file.split('/')
        if (!root || parts[0]!==root || !file.endsWith('.py') ||
            parts.some((_,i)=>i && !inputs.has(parts.slice(0,i).join('/')+'/__init__.py')))
          return {packages:installed,files:[],exit:0}
      }
    }
    const options={encoding:'utf8',timeout:120000,maxBuffer:16*1024*1024}
    let result
    if (py) {
      // Import Linter walks packages, so expose only files selected by the catalogue.
      const cwd=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'imports-'))
      try {
        for (const file of [config,...files]) {
          const target=path.join(cwd,file)
          fs.mkdirSync(path.dirname(target),{recursive:true})
          fs.copyFileSync(file,target)
        }
        result=spawnSync(cmd[0],args,{...options,cwd})
      } finally { fs.rmSync(cwd,{recursive:true,force:true}) }
    } else {
      result=spawnSync(cmd[0],[...cmd.slice(1),...args,...files.map(f=>'./'+f)],options)
    }
    if (tooLong(result.error)) throw result.error
    if (result.status !== 0) throw new CheckFailed()
    if (py) {
      if (!/^No sibling cycles KEPT\b/m.test(result.stdout)) throw new CheckFailed()
      return {packages:installed,files,exit:0}
    }
    const report=JSON.parse(result.stdout)
    if (report.summary?.error!==0) throw new CheckFailed()
    return {packages:installed,files:report.modules.map(m=>m.source),exit:0}
  }
  const invoke = (...args) => execute(cmd[0],[...cmd.slice(1),...args])
  function execute(exe,args) {
    const p = spawnSync(exe,args,{encoding:'utf8',timeout:120000,maxBuffer:16*1024*1024})
    if (p.error) throw p.error
    if (p.status === null) throw Error()
    if (p.status !== 0) throw new CheckFailed()
    // basedpyright can diagnose invalid settings on stderr and still exit zero.
    if (pkg === 'basedpyright' && (files.length
      ? /invalid "typeCheckingMode" value:/.test(p.stderr)
      : p.stderr.trim())) throw new CheckFailed()
    return p.stdout
  }
  if (!files.length && pkg === 'ruff') {
    invoke(feature === 'format' ? 'format' : 'check','--config',config,
      ...(feature === 'format' ? ['--check'] : []),'--stdin-filename','empty.py','-')
    return {packages:installed,files:[],exit:0}
  }
  if (!files.length && pkg === 'basedpyright') {
    const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'check-py-'))
    try {
      const probe = path.join(tmp,'empty.py')
      fs.writeFileSync(probe,'')
      const report = JSON.parse(invoke('--project',config,'--outputjson',probe))
      if (report.summary?.filesAnalyzed !== 1) throw new CheckFailed()
    } finally { fs.rmSync(tmp,{recursive:true,force:true}) }
    return {packages:installed,files:[],exit:0}
  }
  if (!files.length && pkg !== 'typescript') {
    if (pkg === 'eslint') invoke('--config',config,'--stdin','--stdin-filename','empty.ts','--max-warnings','0')
    // A project ignore rule can skip the synthetic input before Prettier validates its options.
    else if (pkg === 'prettier') invoke('--config',config,'--stdin-filepath','empty.ts','--ignore-path',require('node:os').devNull)
    else invoke('--version')
    return {packages:installed,files:[],exit:0}
  }
  const inputs = files.map(f => './'+f)
  const reported = lines => lines.filter(Boolean).map(f => path.relative('.',f).split(path.sep).join('/'))
  let covered = files
  if (py && feature === 'tests') {
    function pytest(flag) {
      try { return invoke(flag,...inputs) }
      catch (error) {
        // pytest reads one argument per line. Never let a filename add arguments.
        if (!tooLong(error) || inputs.some(f=>/[\r\n\v\f\x1c-\x1e\x85\u2028\u2029]/.test(f))) throw error
        const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'check-pytest-'))
        try {
          const list = path.join(tmp,'files.txt')
          fs.writeFileSync(list,inputs.join('\n'))
          return invoke(flag,'@'+list)
        } finally {
          fs.rmSync(tmp,{recursive:true,force:true})
        }
      }
    }
    // pyproject.toml already requests -q. A second -q hides the collected test IDs.
    const collected = environment ? null : pytest('--collect-only')
    if (!environment) covered = reported(collected.split(/\r?\n/).filter(l => l.includes('::')).map(l => l.split('::')[0]))
    // Collection and a zero exit can both include files with only skipped tests.
    cmd = [venv,'-I','-B','-c',`
import json, pytest, sys
sys.path.insert(0, ".")
passed = set()
class Results:
    def pytest_runtest_logreport(self, report):
        if report.when == "call" and report.passed:
            passed.add(report.nodeid.split("::", 1)[0])
status = pytest.main(sys.argv[1:], plugins=[Results()])
print("\\n" + json.dumps(sorted(passed)))
sys.exit(status)
`]
    const passed = new Set(reported(JSON.parse(pytest('-q').trimEnd().split('\n').at(-1))))
    covered = covered.filter(file => passed.has(file))
  } else if (py && feature === 'types') {
    const report = JSON.parse(invoke('--project',config,'--outputjson',...inputs))
    if (report.summary?.filesAnalyzed !== files.length) covered = []
  } else if (py && feature === 'format') {
    for (const batch of batches(inputs)) {
      const summary = invoke('format','--config',config,'--check',...batch).trim()
      const noun = batch.length === 1 ? 'file' : 'files'
      if (summary !== batch.length+' '+noun+' already formatted') covered = []
    }
  } else if (feature === 'lint') {
    covered = []
    for (const batch of batches(inputs)) {
      if (py) {
        covered.push(...reported(invoke('check','--config',config,'--show-files',...batch).split(/\r?\n/)))
        invoke('check','--config',config,...batch)
      } else {
        const rows = JSON.parse(invoke('--config',config,'--format','json','--max-warnings','0',...batch))
        covered.push(...reported(rows.map(row => row.filePath)))
      }
    }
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
  } else if (feature === 'format') {
    // The CLI checks a batch but silently skips ignored files. Query the same
    // local package with both CLI ignore paths before accepting its result.
    const inspect = `
      const path = require('node:path')
      const prettier = require(path.resolve(process.argv[1],'prettier'))
      const ignorePath = ['.gitignore','.prettierignore']
      async function inspect() {
        const included = []
        for (const file of process.argv.slice(2)) {
          const info = await prettier.getFileInfo(path.resolve(file),{ignorePath})
          if (info.ignored === false) included.push(file)
        }
        console.log(JSON.stringify(included))
      }
      inspect().catch(() => { process.exitCode = 1 })
    `
    covered = []
    for (const batch of batches(inputs)) {
      const included = JSON.parse(execute(process.execPath,['-e',inspect,'--',environment?.modules || 'node_modules',...batch]))
      covered.push(...reported(included))
      invoke('--config',config,'--check',...batch)
    }
  } else {
    const report = JSON.parse(invoke('run','--reporter=json',...inputs))
    covered = reported(report.testResults.filter(r => r.status === 'passed' && r.assertionResults.some(a => a.status === 'passed')).map(r => r.name))
  }
  return {packages:installed,files:covered,exit:0}
}
if (require.main === module) {
  try {
    let stage = process.argv[2], proposed
    if (stage === 'plan' || stage === 'preview') {
      try { proposed = JSON.parse(fs.readFileSync(0,'utf8')) } catch { throw Error('Invalid tooling choices.') }
      if (stage === 'plan') return console.log(JSON.stringify(plan(proposed)))
      check(process.cwd(),'prove',local,proposed)
      stage = 'verify'
    }
    // Fixed presets already run their own tools. Share the application inventory
    // so their hooks and CI also notice when another language appears.
    const unsupported = stage === 'detect'
      ? snapshot(process.cwd(),process.argv[3],{
          languages:[process.argv[4]], commit:true, features:Object.fromEntries(features.map(key=>[key,true]))
        }).unsupported
      : check(process.cwd(),stage,local,proposed)
    for (const ext of unsupported)
      console.error('tooling: unsupported application extension .'+ext)
  } catch (err) {
    console.error('tooling: '+err.message)
    process.exitCode = 1
  }
}
