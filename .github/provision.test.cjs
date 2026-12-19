'use strict'
const {test} = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {provision} = require('./provision.cjs')
function policy(languages,...on) {
  return {languages,commit:false,features:Object.fromEntries(
    ['format','lint','types','tests'].map(k=>[k,on.includes(k)]))}
}
function fixture(t) {
  const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'tools-'))
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}))
  fs.mkdirSync(path.join(dir,'.github'))
  const read = f=>fs.readFileSync(path.join(dir,f),'utf8')
  const calls = []
  function run(cwd,cmd,args) {
    calls.push([cmd,...args])
    if (cmd==='uv' && args[0]==='lock')
      fs.writeFileSync(path.join(cwd,'uv.lock'),'version = 1\n[[package]]\nname = "ruff"\n')
    if (cmd==='npm' && args[0]==='install') {
      const root = JSON.parse(fs.readFileSync(path.join(cwd,'package.json')))
      const packages={'':root}
      for (const name of Object.keys({...root.dependencies,...root.devDependencies}))
        packages['node_modules/'+name]={version:'1.0.0'}
      fs.writeFileSync(path.join(cwd,'package-lock.json'),JSON.stringify({lockfileVersion:3,packages}))
    }
    return 0
  }
  return {dir,read,calls,run,apply:(choices,runner=run)=>provision(dir,'demo',choices,runner)}
}
function verify(dir) {
  const stub=path.join(dir,'verify-tools.cjs')
  const npm=path.join(dir,'npm.cjs')
  fs.writeFileSync(npm,`
    const fs=require('node:fs')
    const pkg=JSON.parse(fs.readFileSync('package.json'))
    const {packages}=JSON.parse(fs.readFileSync('package-lock.json'))
    const spec=pkg.dependencies.app
    if (packages[''].dependencies.app!==spec || packages['node_modules/app'].version!=='1.0.0') process.exit(2)
    if (spec==='1.0.0' && packages['node_modules/app'].dependencies?.helper==='2.0.0')
      process.exit(packages['node_modules/helper']?.version==='2.0.0'?0:1)
    process.exit(spec==='^1.0.0'?0:1)
  `)
  fs.writeFileSync(stub,`
    const fs=require('node:fs'),path=require('node:path')
    const runner=(${withUvLock})(()=>1)
    const {spawnSync}=require('node:child_process')
    require('node:child_process').spawnSync=(cmd,args,{cwd,env})=>{
      const [tool,...flags]=args.slice(5)
      if (cmd==='bash' && tool==='npm' && cwd!==process.cwd() &&
          flags.join(' ')==='ci --dry-run --offline --ignore-scripts --no-audit --no-fund') {
        const result=spawnSync(process.execPath,[path.join(__dirname,'npm.cjs')],{cwd,env})
        fs.writeFileSync('npm-check',String(result.status))
        return result
      }
      if (cmd!=='bash' || env?.UV_PYTHON_DOWNLOADS!=='never' || cwd===process.cwd() ||
          tool!=='uv' || flags.join(' ')!=='lock --check --offline') return {status:1}
      const status=runner(cwd,tool,flags)
      fs.writeFileSync('uv-check',String(status))
      return {status}
    }
  `)
  fs.rmSync(path.join(dir,'uv-check'),{force:true})
  fs.rmSync(path.join(dir,'npm-check'),{force:true})
  return require('node:child_process').spawnSync(process.execPath,
    ['--require',stub,path.join(__dirname,'provision.cjs'),'--verify'],
    {cwd:dir,encoding:'utf8',env:{...process.env,PATH:''}})
}

test('npm application dependencies survive verification and tool changes',t=>{
  const {dir,apply,read,run,calls}=fixture(t)
  const initial=policy(['typescript'],'format')
  apply(initial)
  const pkg=JSON.parse(read('package.json'))
  pkg.dependencies={app:'^1.0.0'}
  pkg.devDependencies.helper='1.0.0'
  const write=(file,obj)=>fs.writeFileSync(path.join(dir,file),JSON.stringify(obj))
  write('package.json',pkg)
  assert.equal(verify(dir).status,1)
  run(dir,'npm',['install'])
  const lock=JSON.parse(read('package-lock.json'))
  const result=verify(dir)
  assert.equal(result.status,0,result.stderr)
  lock.packages['node_modules/prettier'].version='2.0.0'
  write('package-lock.json',lock)
  assert.equal(verify(dir).status,1)
  run(dir,'npm',['install'])
  calls.length=0
  apply({...initial,commit:true},(cwd,cmd,args)=>{
    if (!args.includes('--dry-run')) return run(cwd,cmd,args)
    assert.notEqual(cwd,dir)
    assert.deepEqual([cmd,...args],['npm','ci','--dry-run','--offline','--ignore-scripts','--no-audit','--no-fund'])
    return 0
  })
  assert.deepEqual(calls.map(c=>c[1]),['ci'])
  apply(policy(['typescript'],'types'))
  assert.deepEqual(JSON.parse(read('package.json')),{...pkg,devDependencies:{helper:'1.0.0',typescript:'*'}})
  assert.equal(verify(dir).status,0)
})

test('verification rejects matching npm root ranges that exclude the locked application version',t=>{
  const {dir,apply,read,run}=fixture(t)
  apply(policy(['typescript'],'format'))
  const pkg=JSON.parse(read('package.json'))
  pkg.dependencies={app:'^2.0.0'}
  fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(pkg))
  run(dir,'npm',['install'])
  const lock=read('package-lock.json')
  assert.equal(JSON.parse(lock).packages['node_modules/app'].version,'1.0.0')
  assert.equal(verify(dir).status,1)
  assert.equal(read('npm-check'),'1')
  assert.equal(read('package-lock.json'),lock)
  assert.equal(fs.existsSync(path.join(dir,'node_modules')),false)
})

test('verification checks transitive dependencies even for exact npm pins',t=>{
  const {dir,apply,read,run}=fixture(t)
  apply(policy(['typescript'],'format'))
  const pkg=JSON.parse(read('package.json'))
  pkg.dependencies={app:'1.0.0'}
  fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(pkg))
  run(dir,'npm',['install'])
  const lock=JSON.parse(read('package-lock.json'))
  lock.packages['node_modules/app'].dependencies={helper:'2.0.0'}
  const write=()=>fs.writeFileSync(path.join(dir,'package-lock.json'),JSON.stringify(lock))
  write()
  assert.equal(verify(dir).status,1)
  assert.equal(read('npm-check'),'1')
  assert.equal(read('package-lock.json'),JSON.stringify(lock))
  lock.packages['node_modules/helper']={version:'2.0.0'}
  write()
  assert.equal(verify(dir).status,0)
  assert.equal(read('npm-check'),'0')
})

test('npm rejects an application addition missing its locked package',t=>{
  const {dir,apply,read,run}=fixture(t)
  apply(policy(['typescript'],'types'))
  const pkg=JSON.parse(read('package.json'))
  pkg.dependencies={app:'1.0.0'}
  fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(pkg))
  run(dir,'npm',['install'])
  const lock=JSON.parse(read('package-lock.json'))
  delete lock.packages['node_modules/app']
  fs.writeFileSync(path.join(dir,'package-lock.json'),JSON.stringify(lock))
  assert.equal(verify(dir).status,1)
})

function withUvLock(run) {
  return function runner(cwd,cmd,args) {
    if (cmd!=='uv' || args[0]!=='lock') return run(cwd,cmd,args)
    const manifest=fs.readFileSync(path.join(cwd,'pyproject.toml'),'utf8')
    const tools=JSON.parse(manifest.match(/^dev = (.*)$/m)[1])
    const app=JSON.parse(manifest.match(/^dependencies = (\[[^\]]*\])/m)[1].replace(/,\s*\]$/,']'))
    const names=app.map(dep=>dep.split('>=')[0])
    const refs=names=>names.map(n=>'{ name = "'+n+'" }').join(', ')
    const metadata=app.map((dep,i)=>'{ name = "'+names[i]+'"'+
      (dep===names[i]?'':', specifier = "'+dep.slice(names[i].length)+'"')+' }')
    const lock='version = 1\n[[package]]\nname = "demo"\n'+
      'version = "0.1.0"\nsource = { virtual = "." }\ndependencies = ['+refs(names)+']\n'+
      '[package.dev-dependencies]\ndev = ['+refs(tools)+']\n'+
      '[package.metadata]\nrequires-dist = ['+metadata.join(', ')+']\n'+
      [...names,...tools].map(n=>'[[package]]\nname = "'+n+'"\nversion = "1.0.0"\n').join('')
    const file=path.join(cwd,'uv.lock')
    if (args.includes('--check')) return fs.readFileSync(file,'utf8')===lock ? 0 : 1
    fs.writeFileSync(file,lock)
    return 0
  }
}

test('disabling the last checks retains locked application dependencies without installing tools',t=>{
  const {dir,apply,read,run,calls}=fixture(t)
  const runner=withUvLock(run)
  apply(policy(['python','typescript'],'format'),runner)
  const pkg=JSON.parse(read('package.json'))
  pkg.dependencies={app:'1.0.0'}
  fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(pkg))
  run(dir,'npm',['install'])
  fs.writeFileSync(path.join(dir,'pyproject.toml'),read('pyproject.toml').replace('dependencies = []','dependencies = ["httpx"]'))
  runner(dir,'uv',['lock'])
  calls.length=0
  apply(policy([]),runner)
  apply(policy([]),runner)
  for (const file of ['package.json','package-lock.json','pyproject.toml','uv.lock']) {
    assert.match(read(file),file.startsWith('package')?/"app"/:/"httpx"/)
    assert.doesNotMatch(read(file),/prettier|ruff/)
  }
  assert.deepEqual(calls,[
    ['npm','ci','--dry-run','--offline','--ignore-scripts','--no-audit','--no-fund'],
    ['npm','install','--package-lock-only','--offline','--ignore-scripts','--no-audit','--no-fund']
  ])
  assert.equal(verify(dir).status,0)
})

function withEnvironment(run) {
  return (cwd,cmd,args)=>{
    if (['sync','ci'].includes(args[0]) && !args.includes('--dry-run')) {
      const folder=path.join(cwd,cmd==='uv'?'.venv':'node_modules')
      fs.mkdirSync(folder,{recursive:true})
      fs.writeFileSync(path.join(folder,'tool'),'installed')
    }
    return run(cwd,cmd,args)
  }
}

test('reactivation restores only the same project’s retained pairs and environments after repeated Off',t=>{
  for (const retain of [true,false]) {
    const {dir,apply,read,run}=fixture(t)
    const on=policy(['python','typescript'],'format')
    const runner=withUvLock(run)
    const install=withEnvironment(runner)
    apply(on,install)
    if (retain) {
      const pkg=JSON.parse(read('package.json'))
      pkg.dependencies={app:'1.0.0'}
      fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(pkg))
      run(dir,'npm',['install'])
      fs.writeFileSync(path.join(dir,'pyproject.toml'),read('pyproject.toml').replace('dependencies = []','dependencies = ["httpx"]'))
      runner(dir,'uv',['lock'])
    }
    apply(policy([]),runner)
    apply(policy([]),()=>assert.fail('Off invoked a tool'))
    if (retain) {
      const before=read('package.json')
      fs.writeFileSync(path.join(dir,'package.json'),'{}')
      assert.throws(()=>apply(policy(['typescript'],'format'),install),/package.json/)
      assert.equal(read('package.json'),'{}')
      fs.writeFileSync(path.join(dir,'package.json'),before)
    }
    const folder=path.join(dir,'node_modules')
    fs.renameSync(folder,folder+'.saved')
    fs.mkdirSync(folder)
    assert.throws(()=>apply(policy(['typescript'],'format'),install),/node_modules|package.json/)
    fs.rmdirSync(folder)
    fs.renameSync(folder+'.saved',folder)
    apply(on,install)
    assert.match(read('package.json'),/prettier/)
    assert.match(read('pyproject.toml'),/ruff/)
    if (retain) {
      assert.match(read('package-lock.json'),/"app"/)
      assert.match(read('uv.lock'),/"httpx"/)
    }
    assert.equal(verify(dir).status,0)
  }
})

test('uv rejects a changed requirement with stale lock metadata',t=>{
  const {dir,apply,read,run}=fixture(t)
  const runner=withUvLock(run)
  apply(policy(['python'],'tests'),runner)
  const app=read('pyproject.toml').replace('dependencies = []','dependencies = ["httpx"]')
  fs.writeFileSync(path.join(dir,'pyproject.toml'),app)
  runner(dir,'uv',['lock'])
  const lock=read('uv.lock')
  fs.writeFileSync(path.join(dir,'pyproject.toml'),app.replace('httpx','httpx>=2'))
  assert.equal(verify(dir).status,1)
  assert.equal(read('uv-check'),'1')
  assert.equal(read('uv.lock'),lock)
})

test('uv application dependencies survive verification and tool changes',t=>{
  const {dir,apply,read,run}=fixture(t)
  const runner=withUvLock(run)
  const initial=policy(['python'],'tests')
  apply(initial,runner)
  const write=(file,text)=>fs.writeFileSync(path.join(dir,file),text)
  const app=read('pyproject.toml').replace('dependencies = []','dependencies = [\n    "httpx",\n]')
  write('pyproject.toml',app)
  assert.equal(verify(dir).status,1)
  runner(dir,'uv',['lock'])
  const result=verify(dir)
  assert.equal(result.status,0,result.stderr)
  assert.equal(read('uv-check'),'0')
  const lock=read('uv.lock')
  write('uv.lock',lock.replace(/pytest"\nversion = "1/,'pytest"\nversion = "2'))
  assert.equal(verify(dir).status,1)
  assert.equal(fs.existsSync(path.join(dir,'uv-check')),false)
  write('uv.lock',lock)
  write('pyproject.toml',app.replace('"-q"','"-x"'))
  assert.equal(verify(dir).status,1)
  write('pyproject.toml',app)
  apply(policy(['python'],'lint'),runner)
  assert.match(read('pyproject.toml'),/"httpx"/)
  assert.doesNotMatch(read('pyproject.toml'),/pytest/)
  assert.match(read('uv.lock'),/"httpx"/)
  assert.equal(verify(dir).status,0)
})

test('a short write during installation or rollback never leaves a truncated managed file',t=>{
  const {apply,read,dir,run}=fixture(t)
  const before=policy(['python'],'format')
  const change=policy(['python'],'lint')
  apply(before)
  const original=read('ruff.toml')
  const control=fixture(t)
  control.apply(change)
  const proposed=control.read('ruff.toml')
  const write=fs.writeFileSync
  let interrupted,edits=0
  t.mock.method(fs,'writeFileSync',(file,data,options)=>{
    if (data===interrupted) {
      edits++
      write(file,data.slice(0,4),options)
      throw Object.assign(Error('Disk full'),{code:'ENOSPC'})
    }
    write(file,data,options)
  })
  interrupted=proposed
  assert.throws(()=>apply(change),/Disk full/)
  assert.equal(edits,1)
  assert.equal(read('ruff.toml'),original)
  assert.equal(verify(dir).status,0)
  interrupted=original
  assert.throws(()=>apply(change,(cwd,cmd,args)=>args[0]==='sync'?1:run(cwd,cmd,args)),/rollback.*ruff\.toml/)
  assert.equal(edits,2)
  assert.equal(read('ruff.toml'),proposed)
  assert.deepEqual(JSON.parse(read('.github/tooling.json')),before)
})

test('failed installation preserves concurrent edits to new and replaced manifests',t=>{
  const {dir,apply,read,run}=fixture(t)
  apply(policy(['python'],'format'))
  const before=read('uv.lock')
  assert.throws(()=>apply(policy(['python','typescript'],'tests'),(cwd,cmd,args)=>{
    if (args[0]!=='ci') return run(cwd,cmd,args)
    for (const file of ['package.json','pyproject.toml'])
      fs.writeFileSync(path.join(dir,file),'concurrent edit')
    return 1
  }),/npm ci/)
  for (const file of ['package.json','pyproject.toml']) assert.equal(read(file),'concurrent edit')
  assert.equal(read('uv.lock'),before)
  assert.equal(fs.existsSync(path.join(dir,'package-lock.json')),false)
})
test('an inherited uv environment cannot redirect the approved installation',t=>{
  const {dir,read}=fixture(t)
  const outside=path.join(dir,'other-project')
  fs.mkdirSync(outside)
  const stub=path.join(dir,'uv.cjs')
  fs.writeFileSync(stub,`
    const fs=require('node:fs'),path=require('node:path')
    require('node:child_process').spawnSync=(cmd,args,{cwd,env})=>{
      const [tool,op]=args.slice(5)
      if (cmd!=='bash' || tool!=='uv' || !args.includes('--offline')) return {status:1}
      if (op==='lock') fs.writeFileSync(path.join(cwd,'uv.lock'),'version = 1\\n[[package]]\\nname = "ruff"\\n')
      else if (op==='sync') {
        const folder=path.resolve(cwd,env.UV_PROJECT_ENVIRONMENT||'.venv')
        if (![path.join(cwd,'.venv'),path.join(cwd,'other-project')].includes(folder)) return {status:1}
        fs.writeFileSync(path.join(folder,'ruff'),'installed')
      } else return {status:1}
      return {status:0}
    }
  `)
  const result=require('node:child_process').spawnSync(process.execPath,
    ['--require',stub,path.join(__dirname,'provision.cjs'),'demo'],{
      cwd:dir,encoding:'utf8',input:JSON.stringify(policy(['python'],'lint')),
      env:{...process.env,PATH:'',HARNESS_ALLOW_TOOL_DOWNLOADS:'no',UV_PROJECT_ENVIRONMENT:outside}
    })
  assert.equal(result.status,0,result.stderr)
  assert.deepEqual(fs.readdirSync(outside),[])
  assert.equal(read('.venv/ruff'),'installed')
})

test('a cold cache needs explicit permission for selected dependencies only',t=>{
  const {dir,read}=fixture(t)
  const stub=path.join(dir,'packages.cjs')
  fs.writeFileSync(stub,`
    const fs=require('node:fs'),path=require('node:path')
    require('node:child_process').spawnSync=(cmd,args,{cwd,env})=>{
      const [tool,op,...flags]=args.slice(5)
      fs.appendFileSync('calls',JSON.stringify([tool,op,...flags])+'\\n')
      if (cmd!=='bash' || env.UV_PYTHON_DOWNLOADS!=='never' || flags.includes('--offline')) return {status:1}
      if (op==='lock') fs.writeFileSync(path.join(cwd,'uv.lock'),'version = 1\\n[[package]]\\nname = "ruff"\\n')
      if (op==='install') {
        const root=JSON.parse(fs.readFileSync(path.join(cwd,'package.json')))
        fs.writeFileSync(path.join(cwd,'package-lock.json'),JSON.stringify({packages:{'':root}}))
      }
      return {status:0}
    }
  `)
  const run=(choices,permission='')=>{
    fs.writeFileSync(path.join(dir,'calls'),'')
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',stub,path.join(__dirname,'provision.cjs'),'demo'],{
        cwd:dir,encoding:'utf8',input:JSON.stringify(choices),
        env:{...process.env,PATH:'',HARNESS_ALLOW_TOOL_DOWNLOADS:permission}
      })
    const calls=read('calls').split('\n').filter(Boolean).map(line=>JSON.parse(line))
    return {status:result.status,stderr:result.stderr,calls}
  }
  const both=['python','typescript']
  const selected=policy(both,'format')
  for (const permission of ['','no']) {
    const result=run(selected,permission)
    assert.equal(result.status,1)
    assert.deepEqual(result.calls,[['uv','lock','--offline']])
    assert.equal(fs.existsSync(path.join(dir,'.github/tooling.json')),false)
  }
  const result=run(selected,'yes')
  assert.equal(result.status,0,result.stderr)
  assert.deepEqual(result.calls,[
    ['uv','lock'],['npm','install','--package-lock-only','--ignore-scripts','--no-audit','--no-fund'],
    ['uv','sync','--locked','--no-install-project'],['npm','ci','--ignore-scripts','--no-audit','--no-fund']
  ])
  assert.match(read('pyproject.toml'),/dev = \["ruff"\]/)
  assert.doesNotMatch(read('ruff.toml'),/lint/)
  assert.deepEqual(Object.keys(JSON.parse(read('package.json')).devDependencies),['prettier'])
  assert.deepEqual(JSON.parse(read('.github/tooling.json')),selected)
  assert.deepEqual(run(selected).calls,[['uv','sync','--offline','--locked','--no-install-project']])
  for (const disabled of [policy(both),policy([],'format')])
    assert.deepEqual(run(disabled,'yes'),{status:0,stderr:'',calls:[]})
})

test('undecided and all disabled save explicit policy without dependencies', t=>{
  for (const c of [policy([],'lint'),policy(['python','typescript'])]) {
    const {dir,apply,calls,read}=fixture(t)
    apply(c)
    assert.deepEqual(JSON.parse(read('.github/tooling.json')),c)
    assert.deepEqual(fs.readdirSync(dir),['.github'])
    assert.deepEqual(calls,[])
    assert.throws(()=>apply({...c,features:{lint:true}}),/choices/)
  }
})

test('format-only prepares one Ruff without lint or pytest configuration', t=>{
  const {apply,calls,read,dir}=fixture(t)
  const c=policy(['python'],'format')
  apply(c)
  assert.match(read('pyproject.toml'),/dev = \["ruff"\]/)
  assert.doesNotMatch(read('pyproject.toml'),/pytest|basedpyright/)
  assert.doesNotMatch(read('ruff.toml'),/lint/)
  assert.deepEqual(fs.readdirSync(dir).sort(),['.github','pyproject.toml','ruff.toml','uv.lock'])
  assert.deepEqual(calls,[['uv','lock','--offline'],['uv','sync','--offline','--locked','--no-install-project']])
  calls.length=0
  apply(c)
  assert.deepEqual(calls,[['uv','sync','--offline','--locked','--no-install-project']])
})

test('isolated pytest can import project modules from a separate tests directory',t=>{
  const {apply,read}=fixture(t)
  apply(policy(['python'],'tests'))
  const settings=read('pyproject.toml').split('[tool.pytest.ini_options]')[1]
  assert.match(settings,/^pythonpath = \["\."\]$/m)
  apply(policy(['python'],'lint'))
  assert.doesNotMatch(read('pyproject.toml'),/pythonpath|pytest/)
})

test('both languages share tools but enable only the approved features',t=>{
  const {apply,dir,read,calls}=fixture(t)
  apply(policy(['python','typescript'],'lint'))
  assert.match(read('ruff.toml'),/\[lint\]/)
  assert.doesNotMatch(read('ruff.toml'),/line-length|\[format\]/)
  assert.deepEqual(Object.keys(JSON.parse(read('package.json')).devDependencies).sort(),
    ['@eslint/js','eslint','typescript','typescript-eslint'])
  assert.match(read('eslint.config.js'),/typescript-eslint/)
  assert.deepEqual(fs.readdirSync(dir).sort(),['.github','eslint.config.js','package-lock.json','package.json','pyproject.toml','ruff.toml','uv.lock'])
  assert.deepEqual(calls.filter(c=>c[0]==='npm'),[
    ['npm','install','--package-lock-only','--offline','--ignore-scripts','--no-audit','--no-fund'],
    ['npm','ci','--offline','--ignore-scripts','--no-audit','--no-fund']])
  const other=fixture(t)
  other.apply(policy(['python','typescript'],'format','types','tests'))
  assert.match(other.read('pyproject.toml'),/\["ruff","basedpyright","pytest"\]/)
  assert.match(other.read('pyproject.toml'),/\[tool.pytest.ini_options\]/)
  assert.equal(JSON.parse(other.read('pyrightconfig.json')).typeCheckingMode,'standard')
  assert.equal(JSON.parse(other.read('tsconfig.json')).compilerOptions.strict,true)
  assert.deepEqual(JSON.parse(other.read('.prettierrc.json')),{})
  assert.deepEqual(Object.keys(JSON.parse(other.read('package.json')).devDependencies).sort(),['prettier','typescript','vitest'])
  assert.equal(fs.existsSync(path.join(other.dir,'eslint.config.js')),false)
})

test('changes retire only owned files, preserve unrelated files and reject drift before installs',t=>{
  const {dir,apply,calls,read}=fixture(t)
  const put=(file,text)=>fs.writeFileSync(path.join(dir,file),text)
  const all=policy(['python','typescript'],'format','lint','tests','types')
  apply(all)
  put('notes.txt','keep')
  calls.length=0
  apply(policy(['python'],'lint'))
  assert.deepEqual(fs.readdirSync(dir).sort(),['.github','notes.txt','pyproject.toml','ruff.toml','uv.lock'])
  assert.equal(read('notes.txt'),'keep')
  assert.equal(calls.some(c=>c[0]==='npm'),false)
  assert.doesNotMatch(read('pyproject.toml'),/pytest|basedpyright/)
  put('package.json','mine')
  calls.length=0
  assert.throws(()=>apply(all),/package.json/)
  assert.equal(read('package.json'),'mine')
  put('ruff.toml','custom')
  assert.throws(()=>apply(policy([])),/ruff.toml/)
  assert.equal(read('ruff.toml'),'custom')
  assert.deepEqual(calls,[])
})

test('failed lock or restore never publishes new choices and never echoes tool output',t=>{
  const {dir,read,apply}=fixture(t)
  const old=policy(['python'],'format')
  apply(old)
  const before=read('.github/tooling-files.json')
  for (const failure of ['lock','restore','empty']) {
    assert.throws(()=>apply(policy(['typescript'],'types'),(cwd,cmd,args)=>{
      if (failure==='lock') return 7
      if (args[0]==='ci') throw Error('secret-token')
      fs.writeFileSync(path.join(cwd,'package-lock.json'),failure==='empty'?'':JSON.stringify({
        lockfileVersion:3,packages:{'':JSON.parse(fs.readFileSync(path.join(cwd,'package.json')))}}))
      return 0
    }),e=>/npm|package-lock/.test(e.message) && !e.message.includes('secret-token'))
    assert.deepEqual(JSON.parse(read('.github/tooling.json')),old)
    assert.equal(read('.github/tooling-files.json'),before)
    assert.deepEqual(fs.readdirSync(dir).sort(),['.github','pyproject.toml','ruff.toml','uv.lock'])
  }
  apply(policy([]))
  assert.deepEqual(fs.readdirSync(dir),['.github'])
})

test('a local environment outside the recorded selection is never replaced',t=>{
  for (const [lang,folder] of [['python','.venv'],['typescript','node_modules']]) {
    const {dir,calls,apply}=fixture(t)
    fs.mkdirSync(path.join(dir,folder))
    assert.throws(()=>apply(policy([lang],'format')),/environment/)
    assert.deepEqual(calls,[])
  }
})

test('a new display name keeps the package names and their owned environments across reruns',t=>{
  const {dir,read,apply,run}=fixture(t)
  const selected=policy(['python','typescript'],'format')
  const install=withEnvironment(run)
  apply(selected,install)
  const files=['package.json','package-lock.json','pyproject.toml','uv.lock',
    '.venv/.harness-owner','node_modules/.harness-owner']
  const original=files.map(read)
  for (const name of ['renamed','renamed']) {
    provision(dir,name,selected,install)
    assert.deepEqual(files.map(read),original)
  }
  provision(dir,'renamed',policy([]),install)
  provision(dir,'again',selected,install)
  assert.deepEqual(files.map(read),original)
})

test('a saved policy cannot authorize replacing an unrelated local environment',t=>{
  for (const [lang,folder] of [['python','.venv'],['typescript','node_modules']]) {
    const {dir,apply,read,calls}=fixture(t)
    const selected=policy([lang],'format')
    apply(selected)
    const receipt=read('.github/tooling-files.json')
    calls.length=0
    fs.mkdirSync(path.join(dir,folder))
    fs.writeFileSync(path.join(dir,folder,'local'),'keep')
    assert.throws(()=>apply(selected),/environment/)
    assert.deepEqual(calls,[])
    assert.equal(read(folder+'/local'),'keep')
    assert.equal(fs.existsSync(path.join(dir,folder,'.harness-owner')),false)
    assert.equal(read('.github/tooling-files.json'),receipt)
  }
})

test('a mixed install retries after Python succeeds and npm fails',t=>{
  const {dir,apply,run,read}=fixture(t)
  const both=policy(['python','typescript'],'format')
  let fail=true
  function install(cwd,tool,args) {
    if (args[0]==='sync') {
      fs.mkdirSync(path.join(cwd,'.venv'),{recursive:true})
      fs.writeFileSync(path.join(cwd,'.venv','python'),'installed')
    }
    if (args[0]==='ci' && fail) return 1
    return run(cwd,tool,args)
  }
  assert.throws(()=>apply(both,install),/npm ci/)
  assert.equal(read('.venv/python'),'installed')
  assert.equal(fs.existsSync(path.join(dir,'.github/tooling.json')),false)
  fail=false
  apply(both,install)
  assert.deepEqual(JSON.parse(read('.github/tooling.json')),both)
  assert.match(read('package.json'),/prettier/)
})

test('an environment added during Python sync stops the following npm restore',t=>{
  const {dir,apply,run,read,calls}=fixture(t)
  const selected=policy(['python','typescript'],'format')
  assert.throws(()=>apply(selected,(cwd,tool,args)=>{
    if (args[0]==='sync') {
      fs.mkdirSync(path.join(dir,'node_modules'))
      fs.writeFileSync(path.join(dir,'node_modules','local'),'keep')
    }
    return run(cwd,tool,args)
  }),/node_modules/)
  assert.equal(calls.some(call=>call[1]==='ci'),false)
  assert.equal(read('node_modules/local'),'keep')
  assert.equal(fs.existsSync(path.join(dir,'node_modules','.harness-owner')),false)
})

test('a first restore can retry its own partial installation but cannot claim a replacement',t=>{
  for (const [lang,folder] of [['typescript','node_modules'],['python','.venv']]) {
    for (const scenario of ['partial','replaced','replaced on success']) {
      const {dir,apply,read,run,calls}=fixture(t)
      const selected=policy([lang],'format')
      const environment=path.join(dir,folder)
      const install=withEnvironment(run)
      assert.throws(()=>apply(selected,(cwd,cmd,args)=>{
        const result=install(cwd,cmd,args)
        if (!['ci','sync'].includes(args[0])) return result
        if (scenario!=='partial') {
          fs.renameSync(environment,environment+'.saved')
          fs.mkdirSync(environment)
          fs.writeFileSync(path.join(environment,'local'),'keep')
        }
        return scenario==='replaced on success' ? 0 : 1
      }),scenario==='replaced on success' ? /environment/ : /npm ci|uv sync/)
      assert.equal(fs.existsSync(path.join(dir,'.github/tooling.json')),false)
      calls.length=0
      if (scenario==='partial') {
        apply(selected,install)
        assert.equal(read(folder+'/tool'),'installed')
        assert.deepEqual(JSON.parse(read('.github/tooling.json')),selected)
      } else {
        assert.throws(()=>apply(selected,install),/environment/)
        assert.deepEqual(calls,[])
        assert.equal(read(folder+'/local'),'keep')
        assert.equal(fs.existsSync(path.join(environment,'.harness-owner')),false)
      }
    }
  }
})

test('a failed npm clean install leaves the previous tools usable without a retry',t=>{
  const {dir,run,read,apply}=fixture(t)
  const before=policy(['typescript'],'format')
  apply(before,withEnvironment(run))
  const previous=read('node_modules/.harness-owner')
  assert.throws(()=>apply(policy(['typescript'],'types'),(cwd,tool,args)=>{
    if (args[0]!=='ci') return run(cwd,tool,args)
    const modules=path.join(cwd,'node_modules')
    for (const file of fs.readdirSync(modules)) fs.unlinkSync(path.join(modules,file))
    fs.writeFileSync(path.join(modules,'partial'),'incomplete')
    return 1
  }),/npm ci/)
  assert.equal(read('node_modules/tool'),'installed')
  assert.equal(read('node_modules/.harness-owner'),previous)
  assert.equal(fs.existsSync(path.join(dir,'node_modules/partial')),false)
  assert.deepEqual(JSON.parse(read('.github/tooling.json')),before)
  assert.match(read('package.json'),/prettier/)
})

test('an interrupted npm ci can retry only in the same owned directory',t=>{
  for (const replaced of [false,true]) {
    const {dir,run,read,apply,calls}=fixture(t)
    const selected=policy(['typescript'],'types')
    const modules=path.join(dir,'node_modules')
    apply(selected,withEnvironment(run))
    assert.throws(()=>apply(selected,()=>{
      if (replaced) {
        fs.renameSync(modules,modules+'.saved')
        fs.mkdirSync(modules)
        fs.writeFileSync(path.join(modules,'local'),'keep')
      } else {
        // npm ci clears the contents of node_modules before installing.
        for (const file of fs.readdirSync(modules)) fs.unlinkSync(path.join(modules,file))
      }
      return 1
    }),/npm ci/)
    calls.length=0
    if (replaced) {
      assert.throws(()=>apply(selected),/node_modules/)
      assert.equal(read('node_modules/local'),'keep')
      assert.deepEqual(calls,[])
    } else {
      apply(selected)
      assert.deepEqual(calls.map(call=>call[1]),['ci'])
    }
  }
})

test('128 policies prepare exactly the requested direct dependencies and settings',t=>{
  for (const languages of [[],['python'],['typescript'],['typescript','python']]) {
    for (const commit of [false,true]) for (let mask=0;mask<16;mask++) {
      const {dir,calls,read,apply}=fixture(t)
      const flags=['format','lint','types','tests'].filter((_,i)=>mask&(1<<i))
      const c={...policy(languages,...flags),commit}
      apply(c)
      assert.deepEqual(JSON.parse(read('.github/tooling.json')),c)
      const expected=['.github']
      const py=languages.includes('python') && mask!==0
      const ts=languages.includes('typescript') && mask!==0
      assert.equal(calls.filter(a=>a[0]==='uv').length,py?2:0)
      assert.equal(calls.filter(a=>a[0]==='npm').length,ts?2:0)
      if (py) {
        expected.push('pyproject.toml','uv.lock')
        const deps=[]
        if (mask&3) {deps.push('ruff');expected.push('ruff.toml')}
        if (mask&4) {deps.push('basedpyright');expected.push('pyrightconfig.json')}
        if (mask&8) deps.push('pytest')
        assert.deepEqual(JSON.parse(read('pyproject.toml').match(/^dev = (.*)$/m)[1]),deps)
      }
      if (ts) {
        expected.push('package.json','package-lock.json')
        const deps=[]
        if (mask&1) {deps.push('prettier');expected.push('.prettierrc.json')}
        if (mask&2) {deps.push('eslint','@eslint/js','typescript-eslint');expected.push('eslint.config.js')}
        if (mask&6) deps.push('typescript')
        if (mask&4) expected.push('tsconfig.json')
        if (mask&8) deps.push('vitest')
        assert.deepEqual(Object.keys(JSON.parse(read('package.json')).devDependencies).sort(),deps.sort())
      }
      assert.deepEqual(fs.readdirSync(dir).sort(),expected.sort())
    }
  }
})

test('generated policy drives actual staged and committed inventory independently',t=>{
  const {dir,apply}=fixture(t)
  const git=(...args)=>require('node:child_process').execFileSync('git',args,{cwd:dir,stdio:'pipe'})
  const put=(file,text)=>fs.writeFileSync(path.join(dir,file),text)
  git('init','-q')
  put('.github/harness-paths','.github/\neslint.config.js\n')
  put('main.ts','export const x=1')
  apply(policy(['typescript'],'lint'))
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','fixture')
  const check=require('./tooling.cjs').check
  const events=[]
  function run(job) {events.push(job.feature);return {...job,exit:0}}
  check(dir,'commit',run)
  assert.deepEqual(events,[])
  check(dir,'ci',run)
  assert.deepEqual(events,['lint'])
  apply({...policy(['typescript'],'types'),commit:true})
  git('add','-A')
  check(dir,'commit',run)
  assert.deepEqual(events,['lint','types'])
  assert.throws(()=>check(dir,'ci',run),/mismatched/)
})

test('boundaries install only selected settings and retire unchanged files on opt-out', t=>{
  const {apply,read,dir}=fixture(t)
  const c=policy(['python','typescript'])
  const before=fs.readdirSync(dir)
  apply({...c,boundaries:c.languages})
  assert.match(read('.importlinter'),/type = acyclic_siblings/)
  assert.match(read('.importlinter'),/ignore_imports/)
  const config=require(path.join(dir,'.dependency-cruiser.cjs'))
  assert.equal(config.forbidden[0].to.circular,true)
  assert.deepEqual(JSON.parse(read('.dependency-cruiser-known-violations.json')),[])
  assert.deepEqual(Object.keys(JSON.parse(read('package.json')).devDependencies),['dependency-cruiser','typescript'])
  apply(c)
  assert.deepEqual(fs.readdirSync(dir),before)
})

test('concurrent baseline edits during restore stop publication and survive rollback',t=>{
  const {dir,apply,read,selected,run,edits}=reviewedCycles(t)
  const receipt=read('.github/tooling-files.json')
  const choices=read('.github/tooling.json')
  const file='.dependency-cruiser-known-violations.json'
  const concurrent=edits[file].replace('a.ts','c.ts')
  assert.throws(()=>apply({...selected,commit:true},(cwd,tool,args)=>{
    if (args[0]==='ci') fs.writeFileSync(path.join(dir,file),concurrent)
    return run(cwd,tool,args)
  }),/concurrent.*known-violations/)
  assert.equal(read(file),concurrent)
  assert.equal(read('.github/tooling-files.json'),receipt)
  assert.equal(read('.github/tooling.json'),choices)
})

test('boundary opt-out keeps edited baselines through partial and repeated Off and reactivation',t=>{
  const {dir,apply,read,selected,edits}=reviewedCycles(t)
  const off=policy(selected.languages)
  for (const choice of [{...policy(selected.languages,'format'),boundaries:['typescript']},off,off,selected]) {
    apply(choice)
    for (const [file,text] of Object.entries(edits)) assert.equal(read(file),text)
    const result=verify(dir)
    assert.equal(result.status,0,result.stderr)
    if (choice===off) {
      assert.doesNotMatch(result.stdout,/importlinter|dependency-cruiser/)
      assert.equal(fs.existsSync(path.join(dir,'.dependency-cruiser.cjs')),false)
    }
  }
  apply(off)
  const changed='.importlinter'
  fs.appendFileSync(path.join(dir,changed),'type = layers\n')
  assert.throws(()=>apply(selected),/\.importlinter/)
  assert.equal(read(changed),edits[changed]+'type = layers\n')
})

function reviewedCycles(t) {
  const project=fixture(t)
  const {dir,apply,read}=project
  const languages=['python','typescript']
  const selected={...policy(languages),boundaries:languages}
  apply(selected)
  const original=read('.importlinter')
  const edits={
    '.importlinter':original+'ignore_imports =\n    app.store -> app.ui\n',
    '.dependency-cruiser-known-violations.json':
      '[\n  {"from":"a.ts","to":"b.ts","rule":{"name":"no-cycles"}}\n]\n'
  }
  for (const [file,text] of Object.entries(edits)) fs.writeFileSync(path.join(dir,file),text)
  return {...project,selected,original,edits}
}

test('repeat provisioning preserves reviewed cycles until the operator clears them',t=>{
  const {dir,apply,read,selected,original,edits}=reviewedCycles(t)
  for (const choice of [selected,{...selected,commit:true}]) {
    apply(choice)
    for (const [file,text] of Object.entries(edits)) assert.equal(read(file),text)
    assert.equal(verify(dir).status,0)
  }
  fs.writeFileSync(path.join(dir,'.importlinter'),original)
  fs.writeFileSync(path.join(dir,'.dependency-cruiser-known-violations.json'),'[]\n')
  assert.equal(verify(dir).status,0)
})

test('project layer and public-entry rules extend the TypeScript cycle rule through reconfiguration',t=>{
  const {dir,apply,read,selected,edits}=reviewedCycles(t)
  const file='.dependency-cruiser-rules.json'
  const rules=[
    {name:'storage-below-ui',severity:'error',from:{path:'^src/store'},to:{path:'^src/ui'}},
    {name:'through-api',severity:'error',from:{pathNot:'^src/api[.]ts$'},to:{path:'^src/internal/'}}
  ]
  const text=JSON.stringify(rules,null,2)+'\n'
  const write=data=>fs.writeFileSync(path.join(dir,file),data)
  write(text)
  const config=path.join(dir,'.dependency-cruiser.cjs')
  assert.deepEqual(require(config).forbidden.slice(1),rules)
  const off=policy(selected.languages)
  for (const choice of [selected,off,off,selected]) {
    apply(choice)
    assert.equal(read(file),text)
    assert.equal(read('.dependency-cruiser-known-violations.json'),edits['.dependency-cruiser-known-violations.json'])
    const result=verify(dir)
    assert.equal(result.status,0,result.stderr)
    assert.equal(result.stdout.split(/\r?\n/).includes(file),choice===selected)
  }
  delete require.cache[config]
  assert.deepEqual(require(config).forbidden,[{name:'no-cycles',severity:'error',from:{},to:{circular:true}},...rules])
  for (const bad of ['[', '{}',text.replace('storage-below-ui','no-cycles'),
    text.replace('error','ignore'),text.replace('^src/ui','[')]) {
    write(bad)
    assert.match(verify(dir).stderr,/dependency-cruiser-rules/)
  }
  write('[]\n')
  assert.equal(verify(dir).status,0)
  fs.appendFileSync(config,'\nmodule.exports.forbidden = []\n')
  assert.match(verify(dir).stderr,/dependency-cruiser\.cjs/)
})

test('verification accepts TypeScript known cycles without trusting edited JavaScript',t=>{
  const {dir,apply,read}=fixture(t)
  const file='.dependency-cruiser-known-violations.json'
  const write=text=>fs.writeFileSync(path.join(dir,file),text)
  apply({...policy(['typescript']),boundaries:['typescript']})
  const cycle={from:'src/store.ts',to:'src/ui.ts',rule:{name:'no-cycles',severity:'error'}}
  write(JSON.stringify([cycle]))
  const result=verify(dir)
  assert.equal(result.status,0,result.stderr)
  assert.ok(result.stdout.split(/\r?\n/).includes(file))
  for (const invalid of ['[','{}','[{}]',JSON.stringify([{...cycle,to:null}]),
      JSON.stringify([{...cycle,rule:{name:'other'}}])]) {
    write(invalid)
    assert.match(verify(dir).stderr,/known-violations/)
  }
  write(JSON.stringify([cycle]))
  const config='.dependency-cruiser.cjs'
  fs.writeFileSync(path.join(dir,config),read(config).replace('error','ignore'))
  assert.match(verify(dir).stderr,/\.dependency-cruiser\.cjs/)
})

test('first boundary opt-in for an existing application uses its one top-level Python package',t=>{
  const {dir,apply,read}=fixture(t)
  const selected={...policy(['python']),boundaries:['python']}
  apply(policy(['python'],'format'))
  for (const name of ['ledger','vendor','tests']) {
    fs.mkdirSync(path.join(dir,name))
    fs.writeFileSync(path.join(dir,name,'__init__.py'),'')
  }
  apply(selected)
  const config=read('.importlinter')
  assert.match(config,/^root_package = ledger$/m)
  assert.match(config,/^ancestors = ledger$/m)
  apply(selected)
  assert.equal(read('.importlinter'),config)
  assert.equal(verify(dir).status,0)
})

test('prepare the Python baseline before first opt-in without overwriting an existing file',t=>{
  const {dir,apply,read}=fixture(t)
  apply(policy([]))
  fs.mkdirSync(path.join(dir,'ledger'))
  fs.writeFileSync(path.join(dir,'ledger','__init__.py'),'')
  const prepare=()=>require('node:child_process').spawnSync(process.execPath,
    [require.resolve('./provision.cjs'),'--python-baseline'],{cwd:dir,input:'',encoding:'utf8'})
  const first=prepare()
  assert.equal(first.status,0,first.stderr)
  const text=read('.importlinter')
  assert.match(text,/^root_package = ledger$/m)
  assert.match(text,/^ancestors = ledger$/m)
  assert.match(text,/^# ignore_imports =/m)
  assert.doesNotMatch(text,/^ignore_imports =/m)
  fs.appendFileSync(path.join(dir,'.importlinter'),'# local edit\n')
  assert.match(prepare().stderr,/\.importlinter/)
  assert.equal(read('.importlinter'),text+'# local edit\n')
  assert.deepEqual(JSON.parse(read('.github/tooling.json')),policy([]))
})

test('first Python opt-in accepts a reviewed native cycle exception and keeps it on opt-out',t=>{
  const {dir,apply,read}=fixture(t)
  const selected={...policy(['python']),boundaries:['python']}
  apply(policy([]))
  fs.mkdirSync(path.join(dir,'ledger'))
  fs.writeFileSync(path.join(dir,'ledger','__init__.py'),'')
  const config=path.join(dir,'.importlinter')
  const reviewed=`[importlinter]
root_package = ledger

[importlinter:contract:cycles]
name = No sibling cycles
type = acyclic_siblings
ancestors = ledger
ignore_imports =
    ledger.store -> ledger.ui
`
  const wildcard=reviewed.replace('ledger.store','ledger.*')
  fs.writeFileSync(config,wildcard)
  assert.throws(()=>apply(selected),/\.importlinter/)
  assert.equal(read('.importlinter'),wildcard)
  fs.writeFileSync(config,reviewed)
  for (const choice of [selected,policy([]),selected]) {
    apply(choice)
    assert.equal(read('.importlinter'),reviewed)
    assert.equal(verify(dir).status,0)
  }
})

test('a renamed Python package can add both example contracts without changing the cycle rule',t=>{
  const {dir,apply,read}=fixture(t)
  const selected={...policy(['python']),boundaries:['python']}
  apply(selected)
  const original=read('.importlinter')
  const rules=original.replace('root_package = app','root_package = ledger')
    .replace('ancestors = app','ancestors = ledger')+`
ignore_imports =
    ledger.store -> ledger.ui

[importlinter:contract:layers]
name = UI above storage
type = layers
layers =
    ledger.ui
    ledger.store

[importlinter:contract:api]
name = Enter through the API
type = protected
protected_modules = ledger.internal
allowed_importers = ledger.api
`
  const write=data=>fs.writeFileSync(path.join(dir,'.importlinter'),data)
  write(rules)
  const off=policy([])
  for (const choice of [selected,off,off,selected]) {
    const result=verify(dir)
    assert.equal(result.status,0,result.stderr)
    apply(choice)
    assert.equal(read('.importlinter'),rules)
  }
  for (const bad of [rules.replace('ancestors = ledger','ancestors = app'),
    rules.replace('acyclic_siblings','layers'),rules.replace('ledger.store ->','ledger.* ->'),
    rules.replace(/^\[importlinter:contract:api\]/m,'[importlinter:contract:cycles]'),
    rules.replace(/^type = protected/m,'type = other'),
    rules+'unmatched_ignore_imports_alerting = none\n']) {
    write(bad)
    assert.match(verify(dir).stderr,/\.importlinter/)
  }
  write(original)
  assert.equal(verify(dir).status,0)
})

test('verification allows only explicit Python ignore_imports in the cycle contract',t=>{
  const {dir,apply,read}=fixture(t)
  const file='.importlinter'
  const write=text=>fs.writeFileSync(path.join(dir,file),text)
  apply({...policy(['python']),boundaries:['python']})
  const edited=read(file).replace('# ignore_imports =\n#     app.store -> app.ui',
    'ignore_imports =\n    app.store -> app.ui\n    app.ui.view -> app.store')
  write(edited)
  const result=verify(dir)
  assert.equal(result.status,0,result.stderr)
  assert.ok(result.stdout.split(/\r?\n/).includes(file))
  for (const invalid of [edited.replace('acyclic_siblings','layers'),
      edited.replace('app.store ->','app.* ->'),edited.replace(' -> ',' => '),
      edited+'\nunmatched_ignore_imports_alerting = none\n']) {
    write(invalid)
    assert.match(verify(dir).stderr,/\.importlinter/)
  }
})
