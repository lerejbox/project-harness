'use strict'
const fs = require('node:fs')
const path = require('node:path')
const {plan,knownCycles,projectRules,validRules,pythonRoot,initialPythonPackage} = require('./tooling.cjs')
const {managedFiles} = require('./managed-files.cjs')
const policy = '.github/tooling.json'
const json = obj => JSON.stringify(obj,null,2)+'\n'

const templates = {
  '.importlinter': `[importlinter]
# Use one top-level package with __init__.py in each package directory.
# Set root_package and ancestors to its name. Use that name in added rules too.
root_package = app

[importlinter:contract:cycles]
name = No sibling cycles
type = acyclic_siblings
ancestors = app
# For an existing cycle, list only the reviewed edge under this contract.
# ignore_imports =
#     app.store -> app.ui

# In a flat package, add layers first. Higher layers may import lower ones.
# [importlinter:contract:layers]
# name = UI above storage
# type = layers
# layers =
#     app.ui
#     app.store

# Once a public entry point exists, restrict access to internals.
# [importlinter:contract:api]
# name = Enter through the API
# type = protected
# protected_modules = app.internal
# allowed_importers = app.api
`,
  [knownCycles]: '[]\n',
  [projectRules]: '[]\n',
  '.dependency-cruiser.cjs': `module.exports = {
  forbidden: [
    { name: 'no-cycles', severity: 'error', from: {}, to: { circular: true } },
    // Add reviewed rules to the JSON array in ${projectRules}. Keep this file unchanged.
    // In a flat project start with layers, then restrict access to internals.
    // [
    //   {"name":"storage-below-ui","severity":"error","from":{"path":"^src/store"},"to":{"path":"^src/ui"}},
    //   {"name":"through-api","severity":"error","from":{"pathNot":"^src/api[.]ts$"},"to":{"path":"^src/internal/"}}
    // ]
    ...require('./${projectRules}')
  ],
  options: { doNotFollow: { path: 'node_modules' }, tsPreCompilationDeps: true }
}
`,

  "ruff.toml": `[lint]
select = [
  "F",     # undefined names, unused imports and variables
  "E4", "E7", "E9", # pycodestyle errors that are likely bugs
  "B",     # likely bugs (flake8-bugbear)
  "BLE",   # catching every exception
  "S110", "S112", # swallowed exceptions: try-except-pass, try-except-continue
  "ARG",   # unused arguments
  "ERA",   # commented-out code
  "C90",   # complexity
  "PLR0911", "PLR0912", "PLR0913", "PLR0915", # too many returns, branches, arguments, statements
]

[lint.mccabe]
max-complexity = 10
`,
  "pyrightconfig.json": `{
  "typeCheckingMode": "standard",
  "exclude": [".venv", "**/__pycache__", "**/node_modules"]
}
`,
  "eslint.config.js": `// Linter settings. The rules enforce CODING_STANDARDS.md mechanically:
// likely bugs, swallowed errors, unused code, complexity and file size. Never style.
import js from "@eslint/js";
import tseslint from "typescript-eslint";

export default [
  { ignores: ["dist/", "coverage/"] },
  js.configs.recommended,
  ...tseslint.configs.recommended,
  {
    rules: {
      complexity: ["error", 10],
      "max-lines": ["error", 500],
    },
  },
];
`,
  "tsconfig.json": `{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "noEmit": true,
    "skipLibCheck": true
  },
  "exclude": ["node_modules", "dist"]
}
`,
  ".prettierrc.json": `{}
`,
}

const receipt = '.github/tooling-files.json'
const hash = data=>require('node:crypto').createHash('sha256').update(data).digest('hex')
function managed(selection) {
  const files = new Set([policy])
  for (const [lang,entry] of Object.entries(selection)) {
    const pair = lang==='python' ? ['pyproject.toml','uv.lock'] : ['package.json','package-lock.json']
    for (const file of [...pair,...entry.configs]) files.add(file)
  }
  return files
}

const equal=require('node:util').isDeepStrictEqual
const exactVersion=/^\d+\.\d+\.\d+$/
function npmTools(manifest,lock,tools,reconcile=false) {
  const {dependencies,devDependencies,...settings}=JSON.parse(manifest)
  const {packages,lockfileVersion}=JSON.parse(lock)
  const root=packages['']
  if (!equal(root.dependencies,dependencies) || !equal(root.devDependencies,devDependencies))
    throw Error('Check package-lock.json against package.json.')
  if (reconcile || dependencies) {
    for (const [name,spec] of Object.entries({...dependencies,...devDependencies})) {
      const version=packages['node_modules/'+name]?.version
      if (!version || (exactVersion.test(spec) && version!==spec))
        throw Error('Check direct dependency versions in package-lock.json.')
    }
  }
  const entries=tools.map(name=>[name,devDependencies[name],packages['node_modules/'+name]])
  return hash(json([settings,lockfileVersion,entries]))
}

// Only replace the generated arrays of quoted requirements. Keep the rest byte-for-byte.
const requirements=/^(dependencies|dev) = \[(?:\s*"(?:[^"\\]|\\.)*"\s*,?)*\s*\]$/gm
function pythonParts(manifest,tools) {
  const lists={}
  const settings=manifest.replace(requirements,(line,key)=>{
    lists[key]=JSON.parse(line.slice(line.indexOf('[')).replace(/,\s*\]$/,']'))
    return key+' = []'
  })
  if (!lists.dependencies || !lists.dev || !tools.every(name=>lists.dev.includes(name)))
    throw Error('Review dependencies in pyproject.toml.')
  return {settings,dependencies:lists.dependencies,extra:lists.dev.filter(name=>!tools.includes(name))}
}

function uvTools(manifest,lock,tools) {
  const {settings}=pythonParts(manifest,tools)
  const [header,...blocks]=lock.split(/^\[\[package\]\]$/m)
  const entries=blocks.filter(block=>tools.includes(block.match(/^name = "([^"]+)"$/m)?.[1]))
  return hash(json([settings,header.trim(),entries.map(block=>block.trim())]))
}

function checkPair(previous,manifest,lock,run,tool,args) {
  const work=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'verify-'+tool+'-'))
  try {
    for (const file of [manifest,lock]) fs.writeFileSync(path.join(work,file),previous.get(file))
    try { if (run(work,tool,args)===0) return } catch {}
    throw Error('Check '+lock+' against '+manifest+' with '+[tool,...args].join(' ')+'.')
  } finally {
    fs.rmSync(work,{recursive:true,force:true})
  }
}

function pythonBaseline(dir) {
  return templates['.importlinter'].replace(/\bapp\b/g,initialPythonPackage(dir))
}

// Keep the cycle contract first. Accept only concrete exceptions and the two
// native contract forms shown in the installed file.
function pythonRules(text) {
  const root=pythonRoot(text)
  if (!root) return false
  const settings=s=>s.split(/\r?\n/).filter(line=>line.trim() && !line.startsWith('#'))
  const lines=settings(text)
  for (const line of settings(templates['.importlinter']))
    if (lines.shift()!==line.replace(/\bapp\b/g,root)) return false
  const module=name=>name.startsWith(root+'.') && /^\w+(?:\.[A-Za-z_]\w*)+$/.test(name)
  function list(key,valid,min=1) {
    const line=lines.shift()
    if (line?.split('=')[0].trim()!==key || !line.includes('=')) return false
    const first=line.slice(line.indexOf('=')+1).trim()
    const values=first?[first]:[]
    while (/^[ \t]/.test(lines[0])) values.push(lines.shift().trim())
    return values.length>=min && values.every(valid)
  }
  if (/^ignore_imports[ \t]*=/.test(lines[0]) && !list('ignore_imports',edge=>{
    const pair=edge.split(/ +-> +/)
    return pair.length===2 && pair.every(module)
  })) return false
  const ids=new Set(['[importlinter:contract:cycles]'])
  while (lines.length) {
    const id=lines.shift()
    if (!/^\[importlinter:contract:[\w-]+\]$/.test(id) || ids.has(id) || !/^name = \S/.test(lines.shift())) return false
    ids.add(id)
    const type=lines.shift()
    if (type==='type = layers') {
      if (!list('layers',module,2)) return false
    } else if (type!=='type = protected' || !list('protected_modules',module) || !list('allowed_importers',module)) return false
  }
  return true
}

const editableBoundaries=['.importlinter',knownCycles,projectRules]
function typescriptBaseline(text) {
  let entries
  try { entries=JSON.parse(text) } catch { return false }
  const source=value=>typeof value==='string' && value.trim()!=='' && !/[\0\r\n*?]/.test(value)
  const types=list=>list===undefined || (Array.isArray(list) && list.every(source))
  const step=item=>source(item) || (source(item?.name) && types(item.dependencyTypes))
  return Array.isArray(entries) && entries.every(item=>
    source(item?.from) && source(item.to) &&
    item.rule?.name==='no-cycles' && [undefined,'error'].includes(item.rule.severity) &&
    types(item.dependencyTypes) &&
    (item.cycle===undefined || (Array.isArray(item.cycle) && item.cycle.every(step))))
}

function loadManaged(dir,run,journal) {
  const files=managedFiles(dir,journal)
  const {target,read}=files
  if (!fs.lstatSync(target('.github')).isDirectory()) throw Error('Restore the .github directory.')
  const previous = new Map()
  let old={}
  const saved = read(receipt)
  if (saved!==null) {
    const hashes=JSON.parse(saved)
    old=plan(JSON.parse(read(policy)))
    const changed=new Set()
    for (const file of managed(old)) {
      const text=read(file)
      if (text===null || !hashes[file]) throw Error('Review changed or missing '+file)
      if (hash(text)!==hashes[file]) changed.add(file)
      previous.set(file,text)
    }
    if (changed.has('.importlinter')) {
      if (!pythonRules(previous.get('.importlinter')))
        throw Error('Keep the .importlinter cycle contract first, with matching root_package and ancestors. Use explicit ignore_imports and the layer and protected examples.')
      changed.delete('.importlinter')
    }
    if (changed.has(knownCycles)) {
      if (!typescriptBaseline(previous.get(knownCycles)))
        throw Error('List no-cycles violations with from, to and rule.name in '+knownCycles+'.')
      changed.delete(knownCycles)
    }
    if (changed.has(projectRules)) {
      if (!validRules(previous.get(projectRules)))
        throw Error('Use the error rules shown in .dependency-cruiser.cjs for '+projectRules+'.')
      changed.delete(projectRules)
    }
    if (changed.has('package.json') && changed.has('package-lock.json') &&
        npmTools(previous.get('package.json'),previous.get('package-lock.json'),old.typescript.packages,true)===hashes.npm) {
      // Exact direct versions say nothing about the rest of the dependency tree.
      checkPair(previous,'package.json','package-lock.json',run,'npm',
        ['ci','--dry-run','--offline','--ignore-scripts','--no-audit','--no-fund'])
      changed.delete('package.json')
      changed.delete('package-lock.json')
    }
    if (changed.has('pyproject.toml') && changed.has('uv.lock') &&
        uvTools(previous.get('pyproject.toml'),previous.get('uv.lock'),old.python.packages)===hashes.uv) {
      checkPair(previous,'pyproject.toml','uv.lock',run,'uv',['lock','--check','--offline'])
      changed.delete('pyproject.toml')
      changed.delete('uv.lock')
    }
    if (changed.size) throw Error('Review changed or missing '+[...changed].join(', '))
    previous.set(receipt,saved)
  }
  return {previous,...files,old}
}

function provision(dir,project,choices,run,allowDownloads=false,mode,wiring=[],journal) {
  const offline=allowDownloads ? [] : ['--offline']
  const selected = plan(choices)
  const files = {[policy]:json(choices)}
  const {previous,target,read,replace,reserve,rollback,old}=loadManaged(dir,run,journal)
  const expected=new Map(wiring.map(file=>[file,read(file)]))
  const saved=JSON.parse(previous.get(receipt)??'{}')
  // Package names and environment ownership outlive edits to the display name.
  const name=saved.project??project
  if (typeof name!=='string' || !/^[a-z0-9]+(-[a-z0-9]+)*$/.test(name)) throw Error('Supply a project slug.')
  const inactive={}
  const retained=[]
  const environments={}
  const directory=folder=>fs.lstatSync(target(folder),{throwIfNoEntry:false,bigint:true})
  function checkOwner({folder,marker,identity}) {
    const info=directory(folder)
    if (info && (!info.isDirectory() || read(marker)!==identity))
      throw Error('Move the existing '+folder+' environment before preparing tools.')
    return info
  }
  for (const [lang,folder,manifest,lockfile] of [
    ['python','.venv','pyproject.toml','uv.lock'],
    ['typescript','node_modules','package.json','package-lock.json']
  ]) {
    const owner=saved.inactive?.[lang]
    if (!selected[lang]) {
      if (old[lang]) inactive[lang]=name
      else if (owner) {
        inactive[lang]=owner
        for (const file of [manifest,lockfile]) if (saved[file]) retained.push([file,saved[file]])
      }
      continue
    }
    const marker=path.join(folder,'.harness-owner')
    const identity=hash(json([fs.realpathSync(dir),name,lang]))
    if (!old[lang] && owner===name && (saved[manifest] || saved[lockfile])) {
      for (const file of [manifest,lockfile]) {
        const text=read(file)
        if (text===null || hash(text)!==saved[file]) throw Error('Review changed or missing '+file)
        previous.set(file,text)
      }
    }
    environments[lang]={folder,marker,identity}
    checkOwner(environments[lang])
  }
  const next=managed(selected)
  const paused={}
  for (const file of editableBoundaries) {
    const prior=saved.paused?.[file]
    if (!next.has(file)) {
      if (previous.has(file) && hash(previous.get(file))!==saved[file])
        paused[file]={owner:name,digest:hash(previous.get(file))}
      else if (!previous.has(file) && prior) paused[file]=prior
    } else if (!previous.has(file) && prior?.owner===name) {
      const text=read(file)
      if (text===null || hash(text)!==prior.digest) throw Error('Review changed or missing '+file)
      previous.set(file,text)
    } else if (file==='.importlinter' && !previous.has(file)) {
      const text=read(file)
      if (text!==null) {
        if (!pythonRules(text) || !/^ignore_imports[ \t]*=/m.test(text))
          throw Error('Keep the .importlinter cycle contract and list only reviewed edges under ignore_imports.')
        previous.set(file,text)
      }
    }
  }
  for (const file of next)
    if (!previous.has(file) && read(file)!==null) throw Error('Preserve existing '+file+' before configuring tooling.')
  const restore = []
  function command(cwd,tool,...args) {
    try { if (run(cwd,tool,args)===0) return } catch {}
    const hint=allowDownloads ? 'Check the package source and tool installation.' :
      'Check the cache or authorize retrieval for this run with HARNESS_ALLOW_TOOL_DOWNLOADS=yes.'
    throw Error('Cannot run '+tool+' '+args[0]+'. '+hint)
  }
  const work = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'prepare-'))
  const storage=journal ? path.dirname(journal) : work
  let keepWork=false
  function lock(manifest,file,tool,...args) {
    if (previous.get(manifest)===files[manifest]) {
      files[file]=previous.get(file)
      return
    }
    fs.writeFileSync(path.join(work,manifest),files[manifest])
    if (previous.has(file)) fs.writeFileSync(path.join(work,file),previous.get(file))
    command(work,tool,...args)
    try {
      const lockfile=path.join(work,file)
      if (!fs.lstatSync(lockfile).isFile()) throw Error()
      files[file]=fs.readFileSync(lockfile,'utf8')
      if (tool==='npm') npmTools(files[manifest],files[file],[])
      else if (!/^version = [1-9]\d*$/m.test(files[file]) || !/^\[\[package\]\]$/m.test(files[file])) throw Error()
    } catch { throw Error('Check '+tool+' output. Missing or inconsistent '+file+'.') }
  }
  function preparePython() {
    const {packages,checks}=selected.python??{packages:[],checks:[]}
    const before=previous.get('pyproject.toml')
    const {extra,dependencies}=before ? pythonParts(before,old.python?.packages??[]) : {extra:[],dependencies:[]}
    if (packages.some(tool=>extra.includes(tool) || dependencies.includes(tool)))
      throw Error('Review existing tool dependencies in pyproject.toml.')
    if (!selected.python && !extra.length && !dependencies.length) return
    const dev=JSON.stringify([...packages,...extra])
    files['pyproject.toml']='[project]\nname = "'+name+'"\nversion = "0.1.0"\nrequires-python = ">=3.12"\ndependencies = []\n\n[dependency-groups]\ndev = '+dev+'\n'
    if (checks.includes('tests')) files['pyproject.toml']+='\n[tool.pytest.ini_options]\naddopts = "-q"\npythonpath = ["."]\n'
    if (before) {
      const deps=before.match(requirements)[0]
      files['pyproject.toml']=files['pyproject.toml'].replace('dependencies = []',()=>deps)
      if (equal(old.python?.packages,packages)) files['pyproject.toml']=before
    }
    lock('pyproject.toml','uv.lock','uv','lock',...offline)
    if (selected.python) restore.push([environments.python,'uv','sync',...offline,'--locked','--no-install-project'])
  }
  function prepareTypescript() {
    const before=previous.get('package.json')
    const pkg=before ? JSON.parse(before) : {name,private:true,type:'module',devDependencies:{}}
    pkg.devDependencies??={}
    for (const tool of old.typescript?.packages??[]) delete pkg.devDependencies[tool]
    if (!selected.typescript && !Object.keys({...pkg.dependencies,...pkg.devDependencies}).length) return
    for (const tool of selected.typescript?.packages??[]) {
      if (Object.hasOwn(pkg.devDependencies,tool) || Object.hasOwn(pkg.dependencies??{},tool))
        throw Error('Review existing dependency '+tool+' in package.json.')
      pkg.devDependencies[tool]='*'
    }
    if (!Object.keys(pkg.devDependencies).length) delete pkg.devDependencies
    files['package.json']=before && equal(pkg,JSON.parse(before)) ? before : json(pkg)
    const flags=[...offline,'--ignore-scripts','--no-audit','--no-fund']
    lock('package.json','package-lock.json','npm','install','--package-lock-only',...flags)
    if (selected.typescript) restore.push([environments.typescript,'npm','ci',...flags])
  }
  try {
    preparePython()
    prepareTypescript()
    for (const {configs,checks} of Object.values(selected)) {
      for (const config of configs) {
        if (config in files) continue
        if (!templates[config]) throw Error('Missing check settings for '+config)
        files[config]=config==='ruff.toml' && !checks.includes('lint') ? 'line-length = 88\n' : templates[config]
        if (config==='.importlinter' && !previous.has(config))
          files[config]=pythonBaseline(dir)
      }
    }
    const hashes=Object.fromEntries([...Object.entries(files).map(([f,text])=>[f,hash(text)]),...retained])
    hashes.project=name
    // Keep receipts anchored to the starting rules so clearing exceptions also verifies.
    for (const file of editableBoundaries) {
      if (!(file in files) || !previous.has(file)) continue
      files[file]=previous.get(file)
      if (saved[file]) hashes[file]=saved[file]
    }
    if (Object.keys(paused).length) hashes.paused=paused
    if (Object.keys(inactive).length) hashes.inactive=inactive
    if (selected.typescript) hashes.npm=npmTools(files['package.json'],files['package-lock.json'],selected.typescript.packages)
    if (selected.python) hashes.uv=uvTools(files['pyproject.toml'],files['uv.lock'],selected.python.packages)
    files[receipt]=json(hashes)
    try {
      for (const [file,text] of Object.entries(files))
        if (file!==policy && file!==receipt) replace(file,previous.get(file)??null,text)
      // Each restore owns its directory even when a later command fails and
      // the new policy and manifests roll back.
      if (mode!=='--prepare') for (const [environment,...args] of restore) {
        const {folder,marker,identity}=environment
        const owned=checkOwner(environment)
        // Reserve the directory before the package client starts. A successful
        // command alone cannot establish which directory it wrote.
        if (owned) reserve(folder,owned,storage)
        else fs.mkdirSync(target(folder))
        const before=directory(folder)
        if (!before?.isDirectory()) throw Error('Review the '+folder+' environment.')
        try {
          command(dir,...args)
        } finally {
          // npm ci can clear the marker before failing. Never claim a replacement.
          const after=directory(folder)
          if (after?.isDirectory() && before.dev===after.dev && before.ino===after.ino && read(marker)===null) {
            if (!owned && !fs.readdirSync(target(folder)).length) fs.rmdirSync(target(folder))
            else fs.writeFileSync(target(marker),identity,{flag:'wx'})
          }
        }
        checkOwner(environment)
      }
      if (mode==='--reconfigure') {
        // Exercise the proposed checks while their inputs can still roll back.
        try {
          require('node:child_process').execFileSync(process.execPath,[require.resolve('./tooling.cjs'),'preview'],
            {cwd:dir,input:files[policy],stdio:['pipe','inherit','inherit']})
        } catch {
          const hint=selected.python?.checks.includes('boundaries') && !previous.has('.importlinter')
            ? ' For existing Python cycles, run node .github/provision.cjs --python-baseline and list only reviewed edges under ignore_imports.'
            : ''
          throw Error('Check the selected tools and settings before retrying.'+hint)
        }
      }
      for (const [file,text] of previous) if (!(file in files) && !(file in paused)) replace(file,text,null)
      for (const file of new Set([...Object.keys(files),...previous.keys()])) {
        const pending=file===policy || file===receipt || file in paused
        expected.set(file,(pending ? previous.get(file) : files[file])??null)
      }
      for (const [file,text] of expected)
        if (read(file)!==text) throw Error('Review concurrent changes to '+file)
      replace(policy,previous.get(policy)??null,files[policy])
      replace(receipt,previous.get(receipt)??null,files[receipt])
    } catch (error) {
      try { rollback(error) }
      catch (failure) {
        keepWork=!journal && failure!==error && fs.readdirSync(work).some(file=>file.startsWith('previous-'))
        throw failure
      }
    }
  } finally {
    if (!keepWork) fs.rmSync(work,{recursive:true,force:true})
  }
}
module.exports = {provision,templates}

if (require.main===module) {
  const run=(cwd,tool,args)=>
    require('node:child_process').spawnSync('bash',['--noprofile','--norc','-c','exec "$@"','tools',tool,...args],
      {cwd,stdio:'ignore',timeout:120000,env:{...process.env,
        UV_PROJECT_ENVIRONMENT:path.join(cwd,'.venv'),UV_PYTHON_DOWNLOADS:'never'}}).status
  try {
    if (process.argv[2]==='--python-baseline') {
      const dir=process.cwd()
      managedFiles(dir).replace('.importlinter',null,pythonBaseline(dir))
      return console.log('In .importlinter, list only reviewed cycle edges under ignore_imports before retrying setup.')
    }
    if (process.argv[2]==='--verify') {
      const {previous}=loadManaged(process.cwd(),run)
      if (!previous.has(policy)) throw Error('Restore the tooling receipt.')
      for (const file of previous.keys()) console.log(file)
      return
    }
    const input=JSON.parse(fs.readFileSync(0,'utf8'))
    const [project,mode,journal,...wiring]=process.argv.slice(2)
    provision(process.cwd(),project,input,run,
      process.env.HARNESS_ALLOW_TOOL_DOWNLOADS==='yes',mode,wiring,journal)
  } catch (e) {
    console.error(e instanceof SyntaxError || e.code ? 'Check tooling choices, file access and the saved records.' : e.message)
    process.exitCode=1
  }
}
