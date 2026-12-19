const {test} = require('node:test')
const assert = require('node:assert/strict')
const {plan, check} = require('./tooling.cjs')
function choices(languages, ...on) {
  return {languages, commit: true, features: Object.fromEntries(
    ['format','lint','types','tests'].map(k => [k,on.includes(k)]))}
}
test('only selected dependencies and settings, even for shared Ruff', () => {
  for (const f of ['format','lint']) {
    const p = plan(choices(['python'], f))
    assert.deepEqual(p.python, {packages:['ruff'], configs:['ruff.toml'], checks:[f]})
  }
  const both = plan(choices(['python','typescript'],'format','lint'))
  assert.deepEqual(both.python.packages, ['ruff'])
  assert.deepEqual(both.typescript.packages, ['prettier','eslint','@eslint/js','typescript-eslint','typescript'])
  assert.deepEqual(plan(choices(['typescript'])), {})
  assert.deepEqual(plan(choices([], 'tests')), {})
  assert.throws(() => plan({...choices([]),features:{lint:'no'}}), /choices/)
})

const {execFileSync} = require('node:child_process')
const fs = require('node:fs')
const path = require('node:path')
function project(t, config, files) {
  const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'catalogue-'))
  t.after(() => fs.rmSync(dir,{recursive:true,force:true}))
  const git = (...args) => execFileSync('git',args,{cwd:dir,stdio:'pipe'})
  const put = (name,data='x') => {
    fs.mkdirSync(path.dirname(path.join(dir,name)),{recursive:true})
    fs.writeFileSync(path.join(dir,name),data)
  }
  git('init','-q')
  put('.github/tooling.json',JSON.stringify(config))
  put('.github/harness-paths','.github/\n.agents/skills/\nscripts/infra.py\n'+
    (config.boundaries?.includes('typescript') ? '.dependency-cruiser.cjs\n.dependency-cruiser-known-violations.json\n.dependency-cruiser-rules.json\n' : '')+
    (config.boundaries?.includes('python') ? '.importlinter\n' : ''))
  if (config.boundaries?.includes('typescript')) put('.dependency-cruiser-rules.json','[]')
  for (const file of files) put(file)
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','fixture')
  return {dir,git,put}
}
test('commit reads index, CI independently reads HEAD, undecided cannot silently pass', t => {
  const {dir,put,git} = project(t,choices([], 'lint'),[
    '.github/check.ts','scripts/infra.py','client/vendor/a.ts','dist/out.js','x.generated.ts','src/main.py'])
  git('rm','-q','src/main.py')
  put('src/new.tsx')
  git('add','.')
  put('.github/tooling.json',JSON.stringify(choices([])))
  assert.throws(() => check(dir,'commit'), /typescript.*lint/)
  assert.throws(() => check(dir,'ci'), /python.*lint/)
})

test('the runner sees only enabled checks and must account for every input', t => {
  const {dir,git,put} = project(t,choices(['python'],'lint'),[
    'src/a.py','src/a b.pyi','src/vendor/x.py','node_modules/x.ts','generated/a.py',
    'dist/build.ts','src/a.generated.ts','.github/x.ts','scripts/infra.py','src/main.go',
    'ruff.toml','pyproject.toml','uv.lock'])
  const calls = []
  const ok = job => {
    calls.push(job)
    return {exit:0,packages:['ruff'],files:job.files}
  }
  assert.deepEqual(check(dir,'ci',ok),['go'])
  assert.deepEqual(calls,[{lang:'python',feature:'lint',packages:['ruff'],config:'ruff.toml',files:['src/a b.pyi','src/a.py']}])
  for (const stage of ['commit','ci']) {
    for (const [override,error] of [[{exit:2},/execution/],[{files:['src/a.py']},/coverage/],[{packages:[]},/dependency/]]) {
      assert.throws(() => check(dir,stage,j => ({...ok(j),...override})),error)
    }
  }
  put('src/a.py','unstaged')
  assert.throws(() => check(dir,'commit',ok), /unstaged/)
  git('add','.')
  git('rm','-q','ruff.toml')
  assert.throws(() => check(dir,'commit',ok), /ruff.toml/)
})
test('commit off leaves CI active, all off needs no settings or runner', t => {
  const c = choices(['typescript'],'types')
  c.commit = false
  const {dir,put,git} = project(t,c,['src/main.mts','src/foo.cts','src/t.tsx','src/test.ts'])
  assert.deepEqual(check(dir,'commit'),[])
  assert.throws(() => check(dir,'ci'),/tsconfig.json/)
  put('.github/tooling.json',JSON.stringify(choices([])))
  git('add','.')
  assert.deepEqual(check(dir,'commit'),[])
  assert.throws(() => check(dir,'ci'),/tsconfig.json/)
})

test('CLI uses only local packages and verifies compiler file output', t => {
  const {dir,put,git} = project(t,choices(['typescript'],'types'),['app.ts'])
  put('package.json',JSON.stringify({devDependencies:{typescript:'1'}}))
  put('package-lock.json','{"packages":{"node_modules/typescript":{"version":"1.0.0"}}}')
  put('tsconfig.json','{}')
  git('add','.')
  const cli = () => require('node:child_process').spawnSync(process.execPath,
    [path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
  assert.match(cli().stderr,/dependency/)
  put('node_modules/typescript/package.json','{"name":"typescript","version":"1.0.0","bin":{"tsc":"fake.cjs"}}')
  put('node_modules/typescript/fake.cjs','console.log("wrong.ts")')
  assert.match(cli().stderr,/coverage/)
  put('node_modules/typescript/fake.cjs','console.error("private diagnostics");process.exit(1)')
  const failed = cli()
  assert.equal(failed.status,1)
  assert.match(failed.stderr,/execution/)
  assert.doesNotMatch(failed.stderr,/private/)
  put('node_modules/typescript/fake.cjs',`
    if (!process.argv.includes("--listFiles") || !process.argv.includes("--noEmit")) process.exit(1)
    console.log(require('node:path').resolve('app.ts'))
  `)
  assert.equal(cli().status,0)
})

test('formatter snapshot checks fit Windows command lines and catch late unstaged edits',t=>{
  const files=Array.from({length:320},(_,i)=>'src/'+'x'.repeat(100)+' '+(1000+i)+'.py')
  const {dir,put}=project(t,choices(['python'],'format'),[...files,'ruff.toml','pyproject.toml','uv.lock'])
  put('inert.cjs',`
    const cp=require('node:child_process')
    const exec=cp.execFileSync
    cp.execFileSync=(exe,args,opts)=>{
      if(args.join(' ').length>32000) throw Error()
      return exec(exe,args,opts)
    }
    cp.spawnSync=(_,args)=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      if(args.join(' ').length>32000) throw Error()
      const files=args.filter(a=>a.startsWith('./'))
      console.log(JSON.stringify(files))
      return {status:0,stdout:files.length+(files.length===1?' file':' files')+' already formatted'}
    }
  `)
  const run=stage=>require('node:child_process').spawnSync(process.execPath,
    ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],{cwd:dir,encoding:'utf8'})
  for(const stage of ['commit','ci']) {
    const clean=run(stage)
    assert.equal(clean.status,0,clean.stderr)
    assert.deepEqual(clean.stdout.trim().split(/\r?\n/).flatMap(line=>JSON.parse(line)),files.map(f=>'./'+f))
  }
  put(files.at(-1),'dirty')
  for(const stage of ['commit','ci']) assert.match(run(stage).stderr,/python format: resolve unstaged/)
})

const longPaths = suffix => Array.from({length:320},(_,i)=>'src/'+'x'.repeat(100)+' '+(1000+i)+suffix)

test('large type checks retain one project and reject late snapshot changes',t=>{
  const files=longPaths('.py')
  const {dir,put,git}=project(t,choices(['python'],'types'),[...files,'pyproject.toml','uv.lock'])
  put('pyrightconfig.json','{}')
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','settings')
  const calls=[]
  const run=job=>{
    calls.push(job.files)
    return {...job,exit:0}
  }
  for(const stage of ['commit','ci']) assert.deepEqual(check(dir,stage,run),[])
  put(files.at(-1),'dirty')
  for(const stage of ['commit','ci']) assert.throws(()=>check(dir,stage,run),/python types: resolve unstaged/)
  assert.deepEqual(calls,[files,files])
})

for(const lang of ['python','typescript']) test('large lint inputs require every file in '+lang,t=>{
  const py=lang==='python'
  const files=longPaths(py?'.py':'.ts')
  const {dir,put,git}=project(t,choices([lang],'lint'),files)
  if(py) {
    for(const name of ['ruff.toml','pyproject.toml','uv.lock']) put(name)
  } else {
    const deps=['eslint','@eslint/js','typescript-eslint','typescript']
    put('eslint.config.js')
    put('package.json',JSON.stringify({devDependencies:Object.fromEntries(deps.map(p=>[p,'*']))}))
    put('package-lock.json',JSON.stringify({packages:Object.fromEntries(deps.map(p=>['node_modules/'+p,{version:'1'}]))}))
    for(const name of deps) put('node_modules/'+name+'/package.json',JSON.stringify({name,version:'1',bin:'stub.cjs'}))
  }
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','settings')
  put('inert.cjs',`
    require('node:child_process').spawnSync=(_,args)=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      if(args.join(' ').length>32000 || !args.includes('--config')) throw Error()
      const inputs=args.filter(a=>a.startsWith('./'))
      if(!args.includes('--show-files')) console.log(JSON.stringify(inputs))
      const rows=inputs.filter(f=>f!==process.env.OMIT)
      return {status:0,stdout:args.includes('ruff') ? rows.join('\\n') : JSON.stringify(rows.map(filePath=>({filePath})))}
    }
  `)
  const run=(stage,omit='')=>require('node:child_process').spawnSync(process.execPath,
    ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],
    {cwd:dir,encoding:'utf8',env:{...process.env,OMIT:omit}})
  for(const stage of ['commit','ci']) {
    const clean=run(stage)
    assert.equal(clean.status,0,clean.stderr)
    assert.deepEqual(clean.stdout.trim().split(/\r?\n/).flatMap(line=>JSON.parse(line)),files.map(f=>'./'+f))
  }
  assert.match(run('commit','./'+files.at(-1)).stderr,/lint: incomplete file coverage/)
})

const cyclePair=`
      const py=exe.includes('lint-imports')
      const file=py?'app/b.py':'b.ts'
      const broken=require('node:fs').readFileSync(require('node:path').join(opts.cwd,file),'utf8').includes('import')
      const stdout=py?'No sibling cycles '+(broken?'BROKEN':'KEPT'):JSON.stringify({
        summary:{error:broken?1:0,violations:broken?[{rule:{name:'no-cycles'}}]:[]},
        modules:[{source:'a.ts'},{source:'b.ts'}]})
      return {status:broken?1:0,stdout}`
const tsProbe=`if(args.includes('--no-ignore-known')) { ${cyclePair} }`

test('oversized boundary graphs fail explicitly without splitting the graph',t=>{
  const run=boundaryCLI(t,'typescript',longPaths('.ts'))
  const result=run('boundaries',tsProbe+`
    const files=args.filter(a=>a.startsWith('./'))
    if(args.join(' ').length>32000) return {status:null,error:{code:'ENAMETOOLONG'}}
    return {status:0,stdout:JSON.stringify({summary:{error:0},modules:files.map(f=>({source:f.slice(2)}))})}
  `)
  assert.equal(result.status,1)
  assert.match(result.stderr,/typescript boundaries: .*command line.*too long/)
})

test('oversized pytest inputs collect and run one complete suite',t=>{
  const files=longPaths('_test.py')
  const {dir,put}=project(t,choices(['python'],'tests'),[...files,'pyproject.toml','uv.lock'])
  put('inert.cjs',`
    require('node:child_process').spawnSync=(_,args)=>{
      if(args.at(-1)==='pytest') return {status:0,stdout:'["9.2.0",["9.2.0"]]'}
      if(args.join(' ').length>32000) return {status:null,error:{code:'E2BIG'}}
      const file=args.find(a=>a.startsWith('@')).slice(1)
      const paths=require('node:fs').readFileSync(file,'utf8').trimEnd().split('\\n')
      console.log(JSON.stringify([args.includes('--collect-only'),paths]))
      return {status:0,stdout:args.includes('--collect-only') ?
        paths.map(f=>f+'::test_ok').join('\\n') : JSON.stringify(paths)}
    }
  `)
  const output=execFileSync(process.execPath,['--require',path.join(dir,'inert.cjs'),
    path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
  const expected=files.map(f=>'./'+f)
  assert.deepEqual(output.trim().split(/\r?\n/).map(line=>JSON.parse(line)),[[true,expected],[false,expected]])
})

test('empty TypeScript projects check Prettier options against TypeScript input',t=>{
  const {dir,put,git}=project(t,choices(['typescript'],'format'),[])
  put('package.json','{"devDependencies":{"prettier":"3"}}')
  put('package-lock.json','{"packages":{"node_modules/prettier":{"version":"3"}}}')
  put('node_modules/prettier/package.json','{"name":"prettier","version":"3","bin":"cli.cjs"}')
  put('node_modules/prettier/cli.cjs',`
    const args=process.argv.slice(2)
    if(args.includes('--version')) process.exit(0)
    if(!args.includes('--config') || !args.includes('--stdin-filepath') ||
       !args[args.indexOf('--stdin-filepath')+1].endsWith('.ts')) process.exit(2)
    const config=JSON.parse(require('node:fs').readFileSync(args[args.indexOf('--config')+1]))
    if(typeof config.tabWidth!=='number') process.exit(1)
  `)
  for(const tabWidth of [2,'wrong']) {
    put('.prettierrc.json',JSON.stringify({tabWidth}))
    git('add','package.json','package-lock.json','.prettierrc.json')
    git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','settings')
    for(const stage of ['ci','commit']) {
      const result=require('node:child_process').spawnSync(process.execPath,
        [path.join(__dirname,'tooling.cjs'),stage],{cwd:dir,encoding:'utf8'})
      assert.equal(result.status,tabWidth===2?0:1,stage+' '+result.stderr)
      if(tabWidth==='wrong') assert.match(result.stderr,/typescript format: execution failed/)
    }
  }
})

test('Prettier shares startup across files while checking ignore rules and the selected config',t=>{
  const files=Array.from({length:12},(_,i)=>'src/file '+i+'.ts')
  const {dir,put,git}=project(t,choices(['typescript'],'format'),files)
  put('package.json','{"devDependencies":{"prettier":"3"}}')
  put('package-lock.json','{"packages":{"node_modules/prettier":{"version":"3"}}}')
  put('.prettierrc.json','{}')
  git('add','.')
  put('node_modules/prettier/package.json','{"name":"prettier","version":"3","bin":"index.js"}')
  put('node_modules/prettier/index.js',`
    const fs=require('node:fs')
    fs.appendFileSync('starts','x')
    const args=process.argv.slice(2)
    const info=file=>({ignored:file.endsWith('file 9.ts') && fs.existsSync('.prettierignore')})
    exports.getFileInfo=async(file,{ignorePath})=>{
      if(!['.gitignore','.prettierignore'].every(f=>ignorePath.includes(f))) throw Error()
      return info(file)
    }
    if(require.main===module) {
      if(args[0]==='--file-info') console.log(JSON.stringify(info(args[1])))
      else {
        if(!args.includes('--check') || args[args.indexOf('--config')+1]!=='.prettierrc.json') process.exit(2)
        fs.appendFileSync('checked',args.filter(a=>a.startsWith('./')).join('\\n')+'\\n')
      }
    }
  `)
  const run=()=>require('node:child_process').spawnSync(process.execPath,
    [path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
  const clean=run()
  assert.equal(clean.status,0,clean.stderr)
  const starts=fs.statSync(path.join(dir,'starts')).size
  assert.deepEqual(fs.readFileSync(path.join(dir,'checked'),'utf8').trim().split('\n').sort(),files.map(f=>'./'+f).sort())
  put('.prettierignore','src/file 9.ts')
  assert.match(run().stderr,/typescript format: incomplete file coverage/)
  assert.ok(starts<=2,'Prettier invocations: '+starts)
})

test('Ruff batches format checks and rejects a short count even on success',t=>{
  const files=Array.from({length:40},(_,i)=>'src/file '+i+'.py')
  const {dir,put}=project(t,choices(['python'],'format'),[...files,'ruff.toml','pyproject.toml','uv.lock'])
  put('inert.cjs',`
    require('node:child_process').spawnSync=(_,args)=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      if(!args.includes('format') || !args.includes('--check') || args[args.indexOf('--config')+1]!=='ruff.toml')
        return {status:2}
      const paths=args.filter(arg=>arg.startsWith('./'))
      console.log(JSON.stringify(paths))
      const count=paths.filter(f=>f!==process.env.IGNORE).length
      return {status:0,stdout:count+(count===1?' file':' files')+' already formatted\\n'}
    }
  `)
  const run=ignore=>require('node:child_process').spawnSync(process.execPath,
    ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),'commit'],
    {cwd:dir,encoding:'utf8',env:{...process.env,IGNORE:ignore}})
  const clean=run('')
  assert.equal(clean.status,0,clean.stderr)
  const calls=clean.stdout.trim().split(/\r?\n/).map(line=>JSON.parse(line))
  assert.deepEqual(calls.flat().sort(),files.map(f=>'./'+f).sort())
  assert.match(run('./src/file 39.py').stderr,/python format: incomplete file coverage/)
  assert.ok(calls.length<=2,'Ruff invocations: '+calls.length)
})

test('format-only Ruff never calls check, lint-only never calls format', t => {
  for (const feature of ['format','lint']) {
    const {dir} = project(t,choices(['python'],feature),['a.py','ruff.toml','pyproject.toml','uv.lock'])
    const child = `
      const cp = require("node:child_process")
      const calls = []
      cp.spawnSync = (_,args) => {
        calls.push(args)
        if (args.includes('-c')) return {status:0,stdout:'["0.17.4",["0.17.4"]]'}
        return {status:0,stdout:args.includes("--show-files") ? "a.py" : "1 file already formatted"}
      }
      process.on('exit', () => console.log(JSON.stringify(calls)))
    `
    const stub = path.join(dir,'inert.cjs')
    fs.writeFileSync(stub,child)
    const calls = JSON.parse(execFileSync(process.execPath,['--require',stub,path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir}))
    const commands = calls.filter(a => a.includes('-m')).map(a => a[a.indexOf('ruff')+1])
    assert.ok(commands.length > 0)
    assert.deepEqual([...new Set(commands)],[feature === 'format' ? 'format' : 'check'])
  }
})

test('pytest needs a passing test in each file even when the suite exits zero',t=>{
  const files=['tests/test_good.py','tests/test_other.py']
  const {dir,put}=project(t,choices(['python'],'tests'),[...files,'pyproject.toml','uv.lock'])
  put('inert.cjs',`
    require('node:child_process').spawnSync=(_,args)=>{
      if(args.at(-1)==='pytest') return {status:0,stdout:'["9.2.0",["9.2.0"]]'}
      if(args.includes('--collect-only')) return {status:0,stdout:
        'tests/test_good.py::test_ok\\ntests/test_other.py::test_skip\\ntests/test_other.py::test_second'}
      return {status:0,stdout:'..s\\n'+process.env.PASSED}
    }
  `)
  for(const passed of [files,[files[0]],[]]) {
    for(const stage of ['ci','commit']) {
      const result=require('node:child_process').spawnSync(process.execPath,
        ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],
        {cwd:dir,encoding:'utf8',env:{...process.env,PASSED:JSON.stringify(passed)}})
      assert.equal(result.status,passed.length===2?0:1,stage+' '+result.stderr)
      if(passed.length<2) assert.match(result.stderr,/python tests: incomplete file coverage/)
    }
  }
})

test('pytest collection with the generated quiet setting must cover each test file', t => {
  const {dir,put,git} = project(t,choices(['python'],'tests'),['app/test_a.py','uv.lock'])
  put('pyproject.toml','[tool.pytest.ini_options]\naddopts = "-q"\n')
  git('add','pyproject.toml')
  put('inert.cjs',`
    require('node:child_process').spawnSync = (_,args) => {
      if (args.at(-1)==='pytest') return {status:0,stdout:'["9.2.0",["9.2.0"]]'}
      if (!args.includes('--collect-only')) return {status:0,stdout:'.\\n["app/test_a.py","app/test_b.py"]'}
      // With two quiet flags pytest reports counts instead of test IDs.
      const quiet = require('node:fs').readFileSync('pyproject.toml','utf8').includes('addopts = "-q"')
      return {status:0,stdout:quiet && args.includes('-q') ? 'app/test_a.py: 1' : 'app/test_a.py::test_add'}
    }
  `)
  const probe = () => require('node:child_process').spawnSync(process.execPath,
    ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
  const clean = probe()
  assert.equal(clean.status,0,clean.stderr)
  put('app/test_b.py','')
  git('add','app/test_b.py')
  const missing = probe()
  assert.equal(missing.status,1)
  assert.match(missing.stderr,/python tests: incomplete file coverage/)
})

test('Python types require evidence that every requested file was analyzed', t => {
  const {dir,put,git} = project(t,choices(['python'],'types'),['a.py','b.py','pyproject.toml','uv.lock'])
  put('pyrightconfig.json','{}')
  git('add','.')
  put('inert.cjs',`
    require('node:child_process').spawnSync = (_,args) => ({
      status:0, stdout: args.includes('-c')?'["1.0",["1.0"]]':JSON.stringify({summary:{filesAnalyzed:args.includes('--outputjson') ? Number(process.env.COUNT) : 0}})
    })
  `)
  function probe(count) {
    return require('node:child_process').spawnSync(process.execPath,['--require',path.join(dir,'inert.cjs'),
      path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8',env:{...process.env,COUNT:String(count)}})
  }
  assert.match(probe(1).stderr,/coverage/)
  assert.equal(probe(2).status,0)
})

test('TypeScript checks only snapshot roots on additions and excludes vendored code', t=>{
  const {dir,put,git}=project(t,choices(['typescript'],'types'),['main.ts','vendor/foo.ts'])
  put('tsconfig.json','{"compilerOptions":{"strict":true}}')
  put('package.json','{"devDependencies":{"typescript":"*"}}')
  put('package-lock.json','{"packages":{"node_modules/typescript":{"version":"6.0.3"}}}')
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','settings')
  put('new file.ts')
  git('add','new file.ts')
  put('scratch.ts')
  put('node_modules/typescript/package.json','{"name":"typescript","version":"6.0.3","bin":{"tsc":"fake.cjs"}}')
  put('node_modules/typescript/fake.cjs',[
    "const fs=require('node:fs'),path=require('node:path')",
    "const project=process.argv[process.argv.indexOf('--project')+1]",
    "const settings=JSON.parse(fs.readFileSync(project))",
    "const files=settings.files || ['main.ts','vendor/foo.ts','new file.ts','scratch.ts']",
    "fs.writeFileSync('roots.json',JSON.stringify(files.map(f=>path.relative('.',path.resolve(path.dirname(project),f)))))",
    "console.log(files.join('\\n'))"
  ].join('\n'))
  for (const stage of ['commit','ci']) {
    execFileSync(process.execPath,[path.join(__dirname,'tooling.cjs'),stage],{cwd:dir})
    assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir,'roots.json'))),
      stage==='commit'?['main.ts','new file.ts']:['main.ts'])
  }
})

test('empty selected projects validate settings and dependencies without requiring source',t=>{
  const {dir,put,git}=project(t,choices(['python'],'lint'),[])
  assert.throws(()=>check(dir,'ci'),/ruff.toml/)
  put('ruff.toml','[lint]')
  put('pyproject.toml','[project]')
  put('uv.lock','version = 1')
  git('add','.')
  for (const stage of ['commit','ci']) {
    if (stage==='ci') git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','settings')
    assert.throws(()=>check(dir,stage,()=>({packages:[]})),/dependency/)
    assert.deepEqual(check(dir,stage,job=>({packages:job.packages,files:[],exit:0})),[])
  }
})

test('wrong and absent TypeScript lock entries stop before the compiler runs',t=>{
  const {dir,put,git}=project(t,choices(['typescript'],'types'),['app.ts'])
  put('tsconfig.json','{}')
  put('package.json','{"devDependencies":{"typescript":"*"}}')
  put('node_modules/typescript/package.json','{"name":"typescript","version":"6.0.3","bin":{"tsc":"fake.cjs"}}')
  put('node_modules/typescript/fake.cjs',"require('node:fs').writeFileSync('ran','yes'); console.log('app.ts')")
  for (const lock of ['{"packages":{"node_modules/typescript":{"version":"5.9.2"}}}','{}']) {
    put('package-lock.json',lock)
    git('add','.')
    const result=require('node:child_process').spawnSync(process.execPath,
      [path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
    assert.equal(result.status,1)
    assert.match(result.stderr,/dependency/)
    assert.equal(fs.existsSync(path.join(dir,'ran')),false)
  }
})

test('Python tools require an installed version present in the uv lock',t=>{
  const {dir,put}=project(t,choices(['python'],'format'),['a.py','ruff.toml','pyproject.toml','uv.lock'])
  put('metadata.cjs',[
    "require('node:child_process').spawnSync=(_,args)=>({status:0,stdout:args.includes('-c')?",
    "JSON.stringify(['0.17.4',JSON.parse(process.env.LOCKED)]):'1 file already formatted'})"
  ].join('\n'))
  for (const locked of [['0.16.0'],[]]) {
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',path.join(dir,'metadata.cjs'),path.join(__dirname,'tooling.cjs'),'ci'],
      {cwd:dir,encoding:'utf8',env:{...process.env,LOCKED:JSON.stringify(locked)}})
    assert.equal(result.status,1)
    assert.match(result.stderr,/dependency/)
  }
})

test('a reported violation differs from a tool that could not start',t=>{
  const {dir,put,git}=project(t,choices(['typescript'],'types'),['main.ts'])
  put('tsconfig.json','{}')
  put('package.json','{"devDependencies":{"typescript":"*"}}')
  put('package-lock.json','{"packages":{"node_modules/typescript":{"version":"6.0.3"}}}')
  git('add','.')
  put('node_modules/typescript/package.json','{"name":"typescript","version":"6.0.3","bin":{"tsc":"fake.cjs"}}')
  put('node_modules/typescript/fake.cjs',"console.error('private details');process.exit(2)")
  const result=require('node:child_process').spawnSync(process.execPath,
    [path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
  assert.equal(result.status,1)
  assert.match(result.stderr,/typescript types: execution failed/)
  assert.doesNotMatch(result.stderr,/private|unavailable/)
})

test('01-glob excludes only direct harness matches at any depth',t=>{
  const {dir,put,git}=project(t,choices([], 'lint'),[])
  put('.github/harness-paths','.github/\nchecks/*.tool.py\n')
  put('lib/checks/run.tool.py')
  git('add','.')
  assert.deepEqual(check(dir,'commit'),[])
  git('-c','user.name=t','-c','user.email=t@example.org','commit','-qm','rules')
  assert.deepEqual(check(dir,'ci'),[])
  put('lib/checks/src/app.tool.py')
  git('add','.')
  assert.throws(()=>check(dir,'commit'),/python.*lint/)
})

test('empty-settings checks run the selected config even before source exists',t=>{
  for (const [lang,feature,config] of [
    ['python','format','ruff.toml'], ['python','lint','ruff.toml'], ['typescript','types','tsconfig.json']
  ]) {
    const py=lang==='python'
    const {dir,put,git}=project(t,choices([lang],feature),py?['pyproject.toml','uv.lock']:[])
    if (!py) {
      put('package.json','{"devDependencies":{"typescript":"*"}}')
      put('package-lock.json','{"packages":{"node_modules/typescript":{"version":"6.0.3"}}}')
      put('node_modules/typescript/package.json','{"name":"typescript","version":"6.0.3","bin":"compiler"}')
    }
    put('double.cjs',`
      const fs=require('node:fs')
      require('node:child_process').spawnSync=(_,args)=>{
        if (args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
        if (args.includes('--version')) return {status:0,stdout:'1'}
        const project=args.indexOf('--project')
        const file=project<0 ? args[args.indexOf('--config')+1] :
          JSON.parse(fs.readFileSync(args[project+1])).extends
        return {status:fs.readFileSync(file,'utf8').includes('broken')?1:0,stdout:''}
      }
    `)
    for (const bad of [false,true]) {
      put(config,py?(bad?'[broken':'line-length = 88'):(bad?'{"compilerOptions":{"target":"broken"}}':'{}'))
      git('add','.')
      const result=require('node:child_process').spawnSync(process.execPath,
        ['--require',path.join(dir,'double.cjs'),path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
      assert.equal(result.status,bad?1:0,lang+' '+feature+' '+result.stderr)
      if (bad) assert.match(result.stderr,/execution failed/)
    }
  }
})

for(const files of [[],['main.py']]) test(
  'Python projects '+(files.length?'with':'without')+' source reject basedpyright settings diagnosed with exit zero',t=>{
  const {dir,put,git}=project(t,choices(['python'],'types'),['pyproject.toml','uv.lock',...files])
  put('double.cjs',`
    require('node:child_process').spawnSync=(_,args)=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      if(args.includes('--version')) return {status:0,stdout:'1'}
      const config=args[args.indexOf('--project')+1]
      const {typeCheckingMode}=JSON.parse(require('node:fs').readFileSync(config))
      return {status:0,stdout:'{"summary":{"filesAnalyzed":1}}',
        stderr:typeCheckingMode==='broken'?'invalid "typeCheckingMode" value: "broken"':''}
    }
  `)
  for(const typeCheckingMode of ['standard','broken']) {
    put('pyrightconfig.json',JSON.stringify({typeCheckingMode}))
    git('add','pyrightconfig.json')
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',path.join(dir,'double.cjs'),path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
    assert.equal(result.status,typeCheckingMode==='standard'?0:1,result.stderr)
    if(typeCheckingMode==='broken') assert.match(result.stderr,/python types: execution failed/)
  }
})

test('empty TypeScript projects reject malformed ESLint settings',t=>{
  const {dir,put,git}=project(t,choices(['typescript'],'lint'),[])
  const deps=['eslint','@eslint/js','typescript-eslint','typescript']
  put('package.json',JSON.stringify({devDependencies:Object.fromEntries(deps.map(p=>[p,'*']))}))
  put('package-lock.json',JSON.stringify({packages:Object.fromEntries(deps.map(p=>['node_modules/'+p,{version:'1'}]))}))
  for(const name of deps) put('node_modules/'+name+'/package.json',JSON.stringify({name,version:'1',bin:'stub.cjs'}))
  put('node_modules/eslint/stub.cjs',`
    const args=process.argv.slice(2)
    if(args.includes('--version')) process.exit(0)
    if(!args.includes('--config')) process.exit(2)
    require('node:fs').readFileSync(args[args.indexOf('--config')+1],'utf8').includes('[broken') && process.exit(2)
  `)
  for(const bad of [false,true]) {
    put('eslint.config.js',bad?'export default [broken':'export default [{files:["**/*.ts"]}]')
    git('add','.')
    const result=require('node:child_process').spawnSync(process.execPath,
      [path.join(__dirname,'tooling.cjs'),'commit'],{cwd:dir,encoding:'utf8'})
    assert.equal(result.status,bad?1:0,result.stderr)
    if(bad) assert.match(result.stderr,/typescript lint: execution failed/)
  }
})

test('suffix-only filenames remain application files under harness globs',t=>{
  const {dir,put,git}=project(t,choices([],'format'),['checks/.tool.py'])
  put('.github/harness-paths','.github/\nchecks/*.tool.py\n')
  git('add','.')
  assert.throws(()=>check(dir,'commit'),/python.*format/)
})

test('boundaries default off and opt in independently by language',()=>{
  const c=choices(['python','typescript'])
  assert.deepEqual(plan(c),{})
  assert.deepEqual(plan({...c,boundaries:[]}),{})
  assert.deepEqual(plan({...c,boundaries:['python']}),{python:{
    packages:['import-linter'],configs:['.importlinter'],checks:['boundaries']}})
  for(const boundaries of [null,true,['python','python'],['go']])
    assert.throws(()=>plan({...c,boundaries}),/choices/)
  assert.throws(()=>plan({...choices([]),boundaries:['typescript']}),/choices/)
})

test('boundaries check only opted-in paths and reject missing or dirty native baselines',t=>{
  const c={...choices(['python','typescript']),boundaries:['typescript']}
  const baseline='.dependency-cruiser-known-violations.json'
  const {dir,git,put}=project(t,c,['src/a.ts','other.py','.dependency-cruiser.cjs'])
  for(const name of ['package.json','package-lock.json']) put(name,'{}')
  const calls=[]
  const run=job=>{calls.push(job); return {...job,exit:0}}
  git('add','.')
  assert.throws(()=>check(dir,'commit',run),/known-violations/)
  put(baseline,'[]')
  git('add','.')
  check(dir,'commit',run)
  assert.deepEqual(calls.map(j=>[j.lang,j.feature,j.files]),[['typescript','boundaries',['src/a.ts']]])
  put(baseline,'[{}]')
  assert.throws(()=>check(dir,'commit',run),/unstaged/)
  put(baseline,'[]')
  put('.dependency-cruiser-rules.json','[{}]')
  assert.throws(()=>check(dir,'commit',run),/unstaged/)
})

function boundaryCLI(t,lang,files,config) {
  const c={...choices([lang]),boundaries:[lang]}
  const {dir,put,git}=project(t,c,files)
  if(lang==='python') {
    put('pyproject.toml')
    put('uv.lock')
    put('.importlinter','[importlinter]\nroot_package = app\n')
  } else {
    const packages=['dependency-cruiser','typescript']
    put('package.json',JSON.stringify({devDependencies:Object.fromEntries(packages.map(p=>[p,'*']))}))
    put('package-lock.json',JSON.stringify({packages:Object.fromEntries(packages.map(p=>['node_modules/'+p,{version:'1'}]))}))
    put('.dependency-cruiser.cjs',config)
    put('.dependency-cruiser-known-violations.json','[]')
    for(const name of packages) put('node_modules/'+name+'/package.json', JSON.stringify({name,version:'1',bin:{[name]:'stub.mjs'}}))
  }
  git('add','.')
  git('-c','user.name=test','-c','user.email=test@example.org','commit','-qm','boundary settings')
  return (stage,stub,{root}={})=>{
    if(root) {
      put('.importlinter','[importlinter]\nroot_package = '+root+'\n')
      git('add','.importlinter')
    }
    put('inert.cjs',`require('node:child_process').spawnSync=(exe,args,opts)=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      ${stub}
    }`)
    return require('node:child_process').spawnSync(process.execPath,
      ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],{cwd:dir,encoding:'utf8'})
  }
}
test('a clean project report cannot replace proof of the mandatory TypeScript cycle rule',t=>{
  const run=boundaryCLI(t,'typescript',['src/main.ts'],'module.exports = { forbidden: [] }')
  const silent=`
    const modules=args.filter(arg=>arg.endsWith('.ts')).map(arg=>({source:arg.replace(/^\\.\\//,'')}))
    return {status:0,stdout:JSON.stringify({modules,summary:{error:0,violations:[]}})}`
  for (const stage of ['commit','ci','boundaries','verify']) {
    const result=run(stage,silent)
    assert.equal(result.status,1,stage)
    assert.match(result.stderr,/typescript boundaries: .*cycle rule/)
  }
})

test('boundaries use native results and report missed files and violations',t=>{
  const ts=boundaryCLI(t,'typescript',['src/a.ts'])
  const report=tsProbe+`if(!args.includes('--ignore-known') || !args.includes('.dependency-cruiser-known-violations.json')) throw Error()
    return {status:0,stdout:JSON.stringify({modules:[{source:'src/a.ts'}],summary:{error:0}})}`
  assert.equal(ts('commit',report).status,0)
  assert.match(ts('commit',report.replace('src/a','src/b')).stderr,/coverage/)
  assert.match(ts('commit',report.replace('error:0','error:1')).stderr,/typescript boundaries: execution failed/)
  const py=boundaryCLI(t,'python',['app/__init__.py','app/a.py'])
  const lint=`if(!exe.includes('lint-imports') || !args.includes('--no-cache')) throw Error()
    return {status:0,stdout:'No sibling cycles KEPT'}`
  assert.equal(py('commit',lint).status,0)
  assert.match(py('commit',lint.replace('KEPT','BROKEN')).stderr,/python boundaries: execution failed/)
  const flat=boundaryCLI(t,'python',['a.py'])
  assert.match(flat('commit',lint).stderr,/coverage/)
  assert.match(flat('commit',lint).stderr,/one top-level package.*__init__\.py.*root_package.*ancestors/)
})

test('boundaries prove a clean pair then a specific cycle, never an arbitrary error',t=>{
  for(const lang of ['python','typescript']) {
    const run=boundaryCLI(t,lang,[])
    const stub=cyclePair
    assert.equal(run('prove',stub).status,0)
    if(lang==='typescript') {
      const jsonExit=stub.replace('status:broken?1:0','status:0')
      assert.equal(run('prove',jsonExit).status,0)
      assert.match(run('prove',jsonExit.replace('no-cycles','other')).stderr,/prove.*cycle/)
    }
    for(const failure of [stub.replace('broken=require','broken=false && require'),
        "return {status:1,stdout:'startup failed'}",stub.replace('BROKEN','OTHER').replace('no-cycles','other')])
      assert.match(run('prove',failure).stderr,/prove.*cycle/)
  }
})

test('Python cycle proof excludes project ignores while regular checks keep them',t=>{
  const {dir,put}=project(t,{...choices(['python']),boundaries:['python']},
    ['pyproject.toml','uv.lock','app/__init__.py','app/store.py','app/ui.py'])
  const contract='[importlinter]\r\nroot_package = app\r\n[importlinter:contract:cycles]\r\n'+
    'name = No sibling cycles\r\ntype = acyclic_siblings\r\nancestors = app\r\n'
  const original=contract+'ignore_imports =\r\n    app.store -> app.ui\r\n'
  put('.importlinter',original)
  put('inert.cjs',`
    const fs=require('node:fs'),path=require('node:path')
    require('node:child_process').spawnSync=(_,args,{cwd})=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      const read=file=>fs.readFileSync(path.join(cwd,file),'utf8')
      const config=read(args[args.indexOf('--config')+1])
      const proof=fs.existsSync(path.join(cwd,'app/b.py'))
      if(config!==(proof?${JSON.stringify(contract)}:${JSON.stringify(original)})) throw Error()
      const broken=proof && read('app/b.py').includes('import')
      console.log(proof?(broken?'broken':'clean'):'project')
      return {status:broken?1:0,stdout:'No sibling cycles '+(broken?'BROKEN':'KEPT')}
    }
  `)
  for(const stage of ['prove','boundaries']) {
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],{cwd:dir,encoding:'utf8'})
    assert.equal(result.status,0,result.stderr)
    assert.deepEqual(result.stdout.trim().split(/\r?\n/),stage==='prove'?['clean','broken']:['project'])
    assert.deepEqual(fs.readFileSync(path.join(dir,'.importlinter')),Buffer.from(original))
  }
})

test('the cycle proof follows the Python root and project checks keep the actual layer contract',t=>{
  const {dir,put}=project(t,{...choices(['python']),boundaries:['python']},
    ['pyproject.toml','uv.lock','ledger/__init__.py','ledger/ui.py','ledger/store.py'])
  put('.importlinter','[importlinter]\nroot_package = ledger\n[importlinter:contract:cycles]\n'+
    'name = No sibling cycles\ntype = acyclic_siblings\nancestors = ledger\n'+
    '[importlinter:contract:layers]\nname = UI above storage\ntype = layers\nlayers =\n    ledger.ui\n    ledger.store\n')
  put('inert.cjs',`
    const fs=require('node:fs'),path=require('node:path')
    require('node:child_process').spawnSync=(_,args,{cwd})=>{
      if(args.includes('-c')) return {status:0,stdout:'["1",["1"]]'}
      const read=file=>fs.readFileSync(path.join(cwd,file),'utf8')
      const config=read('.importlinter')
      const proof=fs.existsSync(path.join(cwd,'ledger/b.py'))
      if(!config.includes('ancestors = ledger') || config.includes('type = layers')===proof) throw Error()
      if(!proof && !fs.existsSync(path.join(cwd,'ledger/ui.py'))) throw Error()
      const broken=proof && read('ledger/b.py').includes('import')
      return {status:broken?1:0,stdout:'No sibling cycles '+(broken?'BROKEN':'KEPT')}
    }
  `)
  for(const stage of ['prove','boundaries']) {
    const result=require('node:child_process').spawnSync(process.execPath,
      ['--require',path.join(dir,'inert.cjs'),path.join(__dirname,'tooling.cjs'),stage],{cwd:dir,encoding:'utf8'})
    assert.equal(result.status,0,result.stderr)
  }
})

test('boundaries run locally with commit checks off and ignore the other language', t=>{
  const c={...choices(['python','typescript'],'lint'),commit:false,boundaries:['python']}
  const {dir}=project(t,c,['app/__init__.py','app/a.py','b.ts','.importlinter','pyproject.toml','uv.lock'])
  const calls=[]
  check(dir,'boundaries',job=>{calls.push(job);return {...job,exit:0}})
  assert.deepEqual(calls.map(j=>[j.feature,j.lang]),[['boundaries','python']])
  assert.deepEqual(check(dir,'commit'),[])
  const off=project(t,choices(['python'],'lint'),['app/a.py'])
  assert.deepEqual(check(off.dir,'boundaries'),[])
})

test('boundaries also prove empty projects and require a registered config',t=>{
  const c={...choices(['python']),boundaries:['python']}
  const {dir,put,git}=project(t,c,['.importlinter','uv.lock','pyproject.toml'])
  const registry=git('ls-files').toString().split('\n').find(f=>f.endsWith('/harness-paths'))
  put(registry,'# missing protected paths\n')
  git('add','.')
  assert.throws(()=>check(dir,'commit',job=>({...job,exit:0})),/register/)
  const empty=boundaryCLI(t,'typescript',[])
  assert.match(empty('commit',"return {status:2,stdout:''}").stderr,/boundaries/)
})

test('Python boundaries cover the app alongside a separate pytest suite',t=>{
  const suite=['tests/__init__.py','tests/conftest.py','tests/helpers.py','tests/test_app.py']
  const files=['app/__init__.py','app/a.py','app/test_internal.py',...suite]
  const lint=`
    const exists=f=>require('node:fs').existsSync(require('node:path').join(opts.cwd,f))
    if(!exe.includes('lint-imports') || !exists('app/a.py') || !exists('app/test_internal.py') ||
       exists('tests')) throw Error()
    return {status:0,stdout:'No sibling cycles KEPT'}`
  const result=boundaryCLI(t,'python',files)('commit',lint)
  assert.equal(result.status,0,result.stderr)
  const extra=boundaryCLI(t,'python',[...files,'other/unrelated.py'])
  assert.match(extra('commit',lint).stderr,/python boundaries: incomplete file coverage/)
  const testsRoot=boundaryCLI(t,'python',suite)('commit',`
    for(const file of ${JSON.stringify(suite)})
      if(!require('node:fs').existsSync(require('node:path').join(opts.cwd,file))) throw Error()
    return {status:0,stdout:'No sibling cycles KEPT'}`,{root:'tests'})
  assert.equal(testsRoot.status,0,testsRoot.stderr)
})

test('boundaries reject an unrelated Python root even when a contract passes',t=>{
  const run=boundaryCLI(t,'python',['app/__init__.py','app/a.py'])
  const stub=`return {status:0,stdout:'No sibling cycles KEPT'}`
  assert.match(run('commit',stub,{'root':'other'}).stderr,/coverage/)
})

test('boundaries honor audit globs and skip opted-out languages across stages',t=>{
  for (const boundaries of [[],['python'],['typescript'],['python','typescript']]) {
    const c={...choices(['python','typescript']),boundaries}
    const {dir,git,put}=project(t,c,['app/a.py','app/__init__.py','lib/checks/demo.tool.py',
      'src/a.ts','src/vendor/skip.ts','pyproject.toml','uv.lock','.importlinter','.dependency-cruiser.cjs'])
    const rules=git('ls-files').toString().split('\n').find(f=>f.endsWith('/harness-paths'))
    put(rules,fs.readFileSync(path.join(dir,rules),'utf8')+'checks/*.tool.py\n')
    put('.dependency-cruiser-known-violations.json','[]')
    put('package.json','{}')
    put('package-lock.json','{}')
    git('add','.')
    git('-c','user.name=t','-c','user.email=t@example.org','commit','-qm','settings')
    for (const stage of ['commit','ci','boundaries']) {
      const calls=[]
      check(dir,stage,job=>{calls.push([job.lang,job.files]);return {...job,exit:0}})
      assert.deepEqual(calls,boundaries.map(lang=>[lang,lang==='python'?['app/__init__.py','app/a.py']:['src/a.ts']]))
    }
  }
})

test('boundaries keep excluded modules out of Python package discovery',t=>{
  const run=boundaryCLI(t,'python',['app/__init__.py','app/a.py','app/generated/__init__.py',
    'app/generated/b.py','app/vendor/x.py'])
  const result=run('commit',`
    const exists=f=>require('node:fs').existsSync(require('node:path').join(opts.cwd||'.',f))
    if(!exists('app/a.py') || !exists('app/__init__.py') || !exists('.importlinter')) throw Error()
    return exists('app/generated/b.py') || exists('app/vendor/x.py')
      ? {status:1,stdout:'No sibling cycles BROKEN'} : {status:0,stdout:'No sibling cycles KEPT'}`)
  assert.equal(result.status,0,result.stderr)
})
