'use strict'
const fs = require('node:fs')
const path = require('node:path')
const {plan} = require('./tooling.cjs')
const policy = '.github/tooling.json'
const json = obj => JSON.stringify(obj,null,2)+'\n'

const templates = {
  '.importlinter': `[importlinter]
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
  '.dependency-cruiser-known-violations.json': '[]\n',
  '.dependency-cruiser.cjs': `module.exports = {
  forbidden: [
    { name: 'no-cycles', severity: 'error', from: {}, to: { circular: true } },
    // Start with layers in a flat project.
    // { name: 'storage-below-ui', severity: 'error', from: { path: '^src/store' }, to: { path: '^src/ui' } },
    // Then allow only the public entry point to reach internals.
    // { name: 'through-api', severity: 'error', from: { pathNot: '^src/api[.]ts$' }, to: { path: '^src/internal/' } },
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
function npmTools(manifest,lock,tools,reconcile=false) {
  const {dependencies,devDependencies,...settings}=JSON.parse(manifest)
  const {packages,lockfileVersion}=JSON.parse(lock)
  const root=packages['']
  if (!equal(root.dependencies,dependencies) || !equal(root.devDependencies,devDependencies))
    throw Error('Check package-lock.json against package.json.')
  if (reconcile || dependencies) {
    for (const [name,spec] of Object.entries({...dependencies,...devDependencies})) {
      const version=packages['node_modules/'+name]?.version
      if (!version || (/^\d+\.\d+\.\d+$/.test(spec) && version!==spec))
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

function checkUvPair(manifest,lock) {
  // Read uv's TOML with the standard library only when reconciling external edits.
  const query=[
    'import json, re, sys, tomllib',
    'project, lock = map(tomllib.loads, json.load(sys.stdin))',
    'packages = {p["name"]: p for p in lock["package"]}',
    'root = packages[project["project"]["name"]]',
    'metadata = root.get("metadata", {})',
    'def check(requested, refs, records):',
    '    specs = {r["name"]: r.get("specifier", "") for r in records}',
    '    names = set()',
    '    for dep in requested:',
    '        base, spec = re.fullmatch(r"([\\w.-]+)(.*)", dep).groups()',
    '        name = re.sub(r"[-_.]+", "-", base.lower())',
    '        if name in names or specs.get(name, "") != spec.replace(" ", ""): sys.exit(1)',
    '        names.add(name)',
    '    if names != {ref["name"] for ref in refs} or not names <= packages.keys(): sys.exit(1)',
    'check(project["project"]["dependencies"], root.get("dependencies", []), metadata.get("requires-dist", []))',
    'check(project["dependency-groups"]["dev"], root["dev-dependencies"]["dev"], metadata.get("requires-dev", {}).get("dev", []))'
  ].join('\n')
  for (const python of process.platform==='win32'?['python','python3']:['python3','python']) {
    const result=require('node:child_process').spawnSync(python,['-I','-B','-c',query],
      {input:JSON.stringify([manifest,lock]),stdio:['pipe','ignore','ignore'],timeout:10000})
    if (result.status===0) return
  }
  throw Error('Check uv.lock against pyproject.toml with Python 3.11 or newer on PATH.')
}

function loadManaged(dir) {
  const target = file=>path.join(dir,file)
  function read(file) {
    const info=fs.lstatSync(target(file),{throwIfNoEntry:false})
    if (!info) return null
    if (!info.isFile() || info.nlink!==1) throw Error('Expected a regular file at '+file)
    return fs.readFileSync(target(file),'utf8')
  }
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
    if (changed.has('package.json') && changed.has('package-lock.json') &&
        npmTools(previous.get('package.json'),previous.get('package-lock.json'),old.typescript.packages,true)===hashes.npm) {
      changed.delete('package.json')
      changed.delete('package-lock.json')
    }
    if (changed.has('pyproject.toml') && changed.has('uv.lock') &&
        uvTools(previous.get('pyproject.toml'),previous.get('uv.lock'),old.python.packages)===hashes.uv) {
      checkUvPair(previous.get('pyproject.toml'),previous.get('uv.lock'))
      changed.delete('pyproject.toml')
      changed.delete('uv.lock')
    }
    if (changed.size) throw Error('Review changed or missing '+[...changed].join(', '))
    previous.set(receipt,saved)
  }
  return {previous,target,read,old}
}

function provision(dir,name,choices,run,allowDownloads=false) {
  const offline=allowDownloads ? [] : ['--offline']
  const selected = plan(choices)
  if (typeof name!=='string' || !/^[a-z0-9]+(-[a-z0-9]+)*$/.test(name)) throw Error('Supply a project slug.')
  const files = {[policy]:json(choices)}
  const {previous,target,read,old}=loadManaged(dir)
  for (const file of managed(selected))
    if (!previous.has(file) && read(file)!==null) throw Error('Preserve existing '+file+' before configuring tooling.')
  for (const [lang,folder,manifest] of [['python','.venv','pyproject.toml'],['typescript','node_modules','package.json']]) {
    if (!selected[lang]) continue
    const info=fs.lstatSync(target(folder),{throwIfNoEntry:false})
    if (info && (!info.isDirectory() || !previous.has(manifest)))
      throw Error('Move the existing '+folder+' environment before preparing tools.')
  }
  const restore = []
  function command(cwd,tool,...args) {
    try { if (run(cwd,tool,args)===0) return } catch {}
    const hint=allowDownloads ? 'Check the package source and tool installation.' :
      'Check the cache or authorize retrieval for this run with HARNESS_ALLOW_TOOL_DOWNLOADS=yes.'
    throw Error('Cannot run '+tool+' '+args[0]+'. '+hint)
  }
  const work = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'prepare-'))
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
    const {extra,dependencies}=before ? pythonParts(before,old.python.packages) : {extra:[],dependencies:[]}
    if (!selected.python && !extra.length && !dependencies.length) return
    const dev=JSON.stringify([...packages,...extra])
    files['pyproject.toml']='[project]\nname = "'+name+'"\nversion = "0.1.0"\nrequires-python = ">=3.12"\ndependencies = []\n\n[dependency-groups]\ndev = '+dev+'\n'
    if (checks.includes('tests')) files['pyproject.toml']+='\n[tool.pytest.ini_options]\naddopts = "-q"\npythonpath = ["."]\n'
    if (before) {
      const deps=before.match(requirements)[0]
      files['pyproject.toml']=files['pyproject.toml'].replace('dependencies = []',()=>deps)
      if (equal(old.python.packages,packages)) files['pyproject.toml']=before
    }
    lock('pyproject.toml','uv.lock','uv','lock',...offline)
    if (selected.python) restore.push(['uv','sync',...offline,'--locked','--no-install-project'])
  }
  function prepareTypescript() {
    const before=previous.get('package.json')
    const pkg=before ? JSON.parse(before) : {name,private:true,type:'module',devDependencies:{}}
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
    if (selected.typescript) restore.push(['npm','ci',...flags])
  }
  try {
    preparePython()
    prepareTypescript()
    for (const {configs,checks} of Object.values(selected)) {
      for (const config of configs) {
        if (config in files) continue
        if (!templates[config]) throw Error('Missing check settings for '+config)
        files[config]=config==='ruff.toml' && !checks.includes('lint') ? 'line-length = 88\n' : templates[config]
      }
    }
    const hashes=Object.fromEntries(Object.entries(files).map(([f,text])=>[f,hash(text)]))
    if (selected.typescript) hashes.npm=npmTools(files['package.json'],files['package-lock.json'],selected.typescript.packages)
    if (selected.python) hashes.uv=uvTools(files['pyproject.toml'],files['uv.lock'],selected.python.packages)
    files[receipt]=json(hashes)
    const updated=[]
    function replace(file,text) {
      const old=previous.get(file)??null
      if (old===text) return
      if (read(file)!==old) throw Error('Review concurrent changes to '+file)
      if (text===null) fs.unlinkSync(target(file))
      else fs.writeFileSync(target(file),text,{flag:old===null?'wx':'w'})
      updated.push([file,text])
    }
    try {
      for (const [file,text] of Object.entries(files))
        if (file!==policy && file!==receipt) replace(file,text)
      for (const args of restore) command(dir,...args)
      for (const file of previous.keys()) if (!(file in files)) replace(file,null)
      replace(policy,files[policy])
      replace(receipt,files[receipt])
    } catch (error) {
      const skipped=[]
      for (const [file,written] of updated.reverse()) {
        try {
          if (read(file)!==written) skipped.push(file)
          else if (previous.has(file)) fs.writeFileSync(target(file),previous.get(file),{flag:written===null?'wx':'w'})
          else fs.unlinkSync(target(file))
        } catch { skipped.push(file) }
      }
      if (skipped.length) throw Error(error.message+' Review files left in place after rollback: '+skipped.join(', '))
      throw error
    }
  } finally {
    fs.rmSync(work,{recursive:true,force:true})
  }
}
module.exports = {provision}

if (require.main===module) {
  try {
    if (process.argv[2]==='--verify') {
      const {previous}=loadManaged(process.cwd())
      if (!previous.has(policy)) throw Error('Restore the tooling receipt.')
      for (const file of previous.keys()) console.log(file)
      return
    }
    const input=JSON.parse(fs.readFileSync(0,'utf8'))
    provision(process.cwd(),process.argv[2],input,(cwd,tool,args)=>
      require('node:child_process').spawnSync('bash',['--noprofile','--norc','-c','exec "$@"','tools',tool,...args],
        {cwd,stdio:'ignore',timeout:120000,env:{...process.env,UV_PYTHON_DOWNLOADS:'never'}}).status,
      process.env.HARNESS_ALLOW_TOOL_DOWNLOADS==='yes')
  } catch (e) {
    console.error(e instanceof SyntaxError || e.code ? 'Check tooling choices, file access and the saved records.' : e.message)
    process.exitCode=1
  }
}
