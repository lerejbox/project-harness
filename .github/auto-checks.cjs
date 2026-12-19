'use strict'
const fs = require('node:fs')
const path = require('node:path')
const {execFileSync,spawnSync} = require('node:child_process')
const settings = require('./harness-settings.cjs')
const {templates} = require('./provision.cjs')
const {inventory,plan,catalogue,batches,local} = require('./tooling.cjs')

function git(...args) {
  return execFileSync('git',args,{encoding:'utf8',maxBuffer:32*1024*1024,stdio:'pipe'})
}

const windows = process.platform === 'win32'
const cache = () => path.join(git('rev-parse','--absolute-git-dir').trim(),'harness-tools')

function installed(modules,name) {
  const root = path.join(modules,name)
  const file = path.join(root,'package.json')
  if (!fs.existsSync(file)) return false
  const pkg = JSON.parse(fs.readFileSync(file,'utf8'))
  if (pkg.name !== name) return false
  if (['@eslint/js','typescript-eslint'].includes(name)) return true
  const bin = typeof pkg.bin === 'string' ? pkg.bin : pkg.bin?.[name === 'typescript' ? 'tsc' : name]
  return !!bin && fs.existsSync(path.join(root,bin))
}
function preparePython(stage,name) {
  const executable = windows ? 'Scripts/python.exe' : 'bin/python'
  const system = windows ? 'python' : 'python3'
  const dir = path.join(cache(),'python')
  const cached = path.join(dir,executable)
  const invoke = (python,...args)=>spawnSync(python,['-I','-B',...args],{stdio:'ignore',timeout:120000}).status === 0
  const present = python=>invoke(python,'-c','import importlib.metadata,sys; importlib.metadata.version(sys.argv[1])',name)
  for (const python of [path.resolve('.venv',executable),cached,system])
    if (present(python)) return {python}
  if (stage === 'doctor') throw Error('Missing '+name+'. Run harness setup.')
  if ((!fs.existsSync(cached) && !invoke(system,'-m','venv',dir)) ||
      !invoke(cached,'-m','pip','install','--disable-pip-version-check',name) || !present(cached))
    throw Error('pip could not install '+name+'. Check Python, venv, pip and package access, then retry.')
  return {python:cached}
}

function prepare(stage,lang,packages) {
  if (lang === 'python') return preparePython(stage,packages[0])
  const project = path.resolve('node_modules')
  const ready = modules => packages.every(name=>installed(modules,name))
  if (ready(project)) return {modules:project}
  const cwd = cache()
  const modules = path.join(cwd,'node_modules')
  const missing = packages.filter(name=>!installed(modules,name))
  if (missing.length) {
    if (stage === 'doctor') throw Error('Missing '+missing.join(', ')+'. Run harness setup.')
    fs.mkdirSync(cwd,{recursive:true})
    const npm = windows ? [process.execPath,path.join(path.dirname(process.execPath),'node_modules/npm/bin/npm-cli.js')] : ['npm']
    const result = spawnSync(npm[0],[...npm.slice(1),'install','--prefix',cwd,'--ignore-scripts',
      '--no-audit','--no-fund','--save-exact',...missing],{cwd,stdio:'ignore',timeout:120000})
    if (result.status !== 0 || !ready(modules))
      throw Error('npm could not install '+missing.join(', ')+'. Check Node, npm and registry access, then retry.')
  }
  return {modules}
}

function defaults(name,tests) {
  if (name === 'pyrightconfig.json') {
    const config = {...JSON.parse(templates[name]),executionEnvironments:[{root:process.cwd()}]}
    if (tests && path.isAbsolute(tests.python)) {
      const venv = path.dirname(path.dirname(tests.python))
      config.venvPath = path.dirname(venv)
      config.venv = path.basename(venv)
    }
    return JSON.stringify(config)
  }
  if (name === 'tsconfig.json' && tests) {
    const config = JSON.parse(templates[name])
    const root = path.join(tests.modules,'vitest')
    const {types} = JSON.parse(fs.readFileSync(path.join(root,'package.json'),'utf8'))
    if (types) config.compilerOptions.paths = {vitest:[path.resolve(root,types)]}
    return JSON.stringify(config)
  }
  return templates[name]
}

function run(lang,feature,files,environment,tests) {
  const [packages,name] = catalogue[lang][feature]
  const parent = environment.modules === path.join(cache(),'node_modules') ? cache() : git('rev-parse','--absolute-git-dir').trim()
  const temp = fs.mkdtempSync(path.join(parent,'checks-'))
  try {
    let config = name
    if (!fs.existsSync(name) && templates[name]) {
      config = path.join(temp,name === 'eslint.config.js' ? 'eslint.config.mjs' : name)
      fs.writeFileSync(config,defaults(name,tests))
    }
    const result = local({lang,feature,packages,config,files},environment)
    if (result.exit !== 0 || files.some(f=>!result.files.includes(f))) throw Error('Incomplete coverage.')
  } catch {
    throw Error(lang+' '+feature+' failed. Check '+packages[0]+' and its settings.')
  } finally {
    fs.rmSync(temp,{recursive:true,force:true})
  }
}
function automatic(stage) {
  const index = stage === 'commit'
  const ci = stage === 'ci'
  const working = !ci && !index
  if (working && !['setup','doctor'].includes(stage)) throw Error('Choose setup, doctor, commit or ci.')
  const revision = ci ? git('rev-parse','--verify','HEAD').trim() : ''
  const read = file => working ? fs.readFileSync(file,'utf8') : git('show',revision+':'+file)
  const {commitHook,checks} = settings.validate(JSON.parse(read(settings.file)))
  if (!ci && !commitHook) return console.log('Local application checks disabled.')
  if (!ci || process.env.GITHUB_EVENT_NAME !== 'pull_request') {
    checks.types = false
    checks.tests = false
  }
  const rules = read('.github/harness-paths').split(/\r?\n/).filter(r=>r && !r.startsWith('#'))
  const list = index ? git('diff','--cached','--name-only','-z','--diff-filter=ACMRT') :
    ci ? git('ls-tree','-rz','--name-only',revision) : git('ls-files','-z','--cached','--others','--exclude-standard')
  const {files,unsupported} = inventory('.',list,rules,working)
  for (const ext of unsupported) console.warn('Unsupported application extension .'+ext)
  const languages = Object.keys(files).filter(lang=>files[lang].length)
  const jobs = plan({languages,features:checks,commit:commitHook})
  if (!Object.keys(jobs).length) return console.log('No applicable application checks.')
  for (const [lang,job] of Object.entries(jobs)) {
    if (!working) {
      const inputs = [...files[lang],...job.configs]
      for (const batch of batches(inputs)) {
        if (git('--literal-pathspecs','diff','--name-only','-z',...(ci ? [revision] : []),'--',...batch))
          throw Error('Resolve unstaged or mismatched inputs before checking '+lang+'.')
      }
    }
    const tests = job.checks.includes('tests') ? files[lang].filter(f=>catalogue[lang].test.test(f)) : []
    const runner = tests.length ? prepare(stage,lang,catalogue[lang].tests[0]) : null
    for (const feature of job.checks) {
      const inputs = feature === 'tests' ? tests : files[lang]
      if (!inputs.length) {
        console.log(lang+' tests skipped. No tests discovered.')
        continue
      }
      const environment = feature === 'tests' ? runner : prepare(stage,lang,catalogue[lang][feature][0])
      if (!working) {
        run(lang,feature,inputs,environment,runner)
        console.log(lang+' '+feature+' passed.')
      }
    }
  }
}

try { automatic(process.argv[2]) }
catch (error) {
  console.error('Application checks failed. '+(error.code || error instanceof SyntaxError || error.status !== undefined ?
    'Check the Git snapshot, file access and .github/harness-config.json.' : error.message))
  process.exitCode = 1
}
