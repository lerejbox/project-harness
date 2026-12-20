'use strict'
const fs = require('node:fs')
const path = require('node:path')
const {execFileSync} = require('node:child_process')
const {createHash} = require('node:crypto')
const manifest = '.harness/manifest.json'
const config = '.github/harness-config.json'
const official = 'lerejbox/project-harness'
const version = /^v(\d+)\.(\d+)\.(\d+)$/
const git = (...args) => execFileSync('git',args,{encoding:'utf8',stdio:'pipe',maxBuffer:32*1024*1024})

function physical(name,cfg) {
  return name.replace(/^\.(agents|claude)\/skills\/(grill|maintain)\//, (prefix,agent,skill) =>
    cfg.skills[skill] ? prefix : '.harness/disabled-skills/'+agent+'-'+skill+'/')
}
function regular(file) {
  if (!/^[\w./-]+$/.test(file) || file.startsWith('/') || file.split('/').some(x=>!x || x==='.' || x==='..'))
    throw Error('Invalid package path '+file)
  let part = ''
  for (const name of file.split('/')) {
    part = part ? part+'/'+name : name
    const stat = fs.lstatSync(part,{throwIfNoEntry:false})
    if (!stat) return false
    if (part===file ? !stat.isFile() : !stat.isDirectory()) throw Error('Unexpected file type at '+part)
  }
  return true
}
function verify(staged=false) {
  const read = file => {
    if (staged) return git('show',':'+file)
    if (!regular(file)) throw Error('Restore '+file+' from Git before continuing.')
    return fs.readFileSync(file,'utf8')
  }
  const info = JSON.parse(read(manifest))
  const cfg = require('./lib/harness-settings.cjs').validate(JSON.parse(read(config)))
  if (info.format!==1 || !version.test(info.release) || !/^[a-f0-9]{40,64}$/.test(info.commit) ||
      !info.files?.['.harness/package.cjs'] || !info.files['.agents/skills/implement/SKILL.md'] ||
      read('.github/harness-version').trim()!==info.commit ||
      read('.github/harness-choices')!=='source='+info.source+'\nrelease='+info.release+'\n')
    throw Error('Restore consistent Project Harness installation records from Git.')
  const tracked = new Map(git('ls-files','-s','-z','--','.harness','.github','.claude','.agents','.codex','CLAUDE.md')
    .split('\0').filter(Boolean).map(line=>line.split('\t').reverse()))
  const algo = git('rev-parse','--show-object-format').trim()
  for (const [name,{mode,sha256}] of Object.entries(info.files)) {
    const file = physical(name,cfg)
    const data = readWorking(file)
    const id = createHash(algo).update('blob '+data.length+'\0').update(data).digest('hex')
    if (createHash('sha256').update(data).digest('hex')!==sha256 ||
        tracked.get(file)!==mode+' '+id+' 0') throw Error('Managed file changed: '+file+'. Preserve edits and restore the release before continuing.')
  }
  for (const file of ['AGENTS.md','CODING_STANDARDS.md']) {
    if (!read(file).trim()) throw Error('Restore project guidance in '+file)
  }
  return {info,cfg}
}
function readWorking(file) {
  if (!regular(file)) throw Error('Missing managed file '+file)
  return fs.readFileSync(file)
}
if (require.main === module) {
  try {
    if (process.argv[2]!=='verify') throw Error('Expected verify')
    verify(process.argv[3]==='--staged')
  } catch (error) { console.error('Harness: '+error.message); process.exitCode=1 }
}
const remote = 'https://github.com/'+official+'.git'
function newer(a,b) {
  const x=a.slice(1).split('.').map(Number), y=b.slice(1).split('.').map(Number)
  return x[0]-y[0] || x[1]-y[1] || x[2]-y[2]
}
// Rebuild both versions in disposable checkouts. Only paths in those release
// manifests can enter the patch. Never use a local list as deletion authority.
function render(dir,tag,cfg) {
  fs.mkdirSync(dir)
  const run = (...args) => git('-C',dir,...args)
  run('init','-q')
  run('fetch','--quiet','--depth=1',remote,'refs/tags/'+tag)
  const commit = run('rev-parse','FETCH_HEAD^{commit}').trim()
  run('-c','core.autocrlf=false','checkout','--quiet','--detach',commit)
  const entries=run('ls-files','-s')
  if (entries.split('\n').some(line=>line && !/^100(644|755) /.test(line)))
    throw Error('Unsupported release file type.')
  const index=path.join(dir,'.git','release-files')
  fs.writeFileSync(index,entries)
  const renderer=path.join(dir,'.github','distribution.cjs')
  if (!fs.existsSync(renderer)) throw Error('This tag predates packaged installations.')
  const cwd=process.cwd()
  try {
    process.chdir(dir)
    const {bash}=require('./lib/harness-providers.cjs')
    const push=execFileSync(bash(),['-c','. .github/onboarding.sh && render_push'],{stdio:'pipe'})
    fs.writeFileSync('.githooks/pre-push',push)
    require(renderer).build(index,JSON.stringify(cfg),tag,commit,official)
    return JSON.parse(fs.readFileSync(manifest,'utf8'))
  } finally { process.chdir(cwd) }
}

function stageTree(repo,dir,info,cfg) {
  const files=[manifest], executable=[]
  for (const [name,entry] of Object.entries(info.files)) {
    const file=physical(name,cfg)
    files.push(file)
    if (entry.mode==='100755') executable.push(file)
  }
  const run=(...args)=>git('--git-dir='+repo,'--work-tree='+dir,...args)
  run('read-tree','--empty')
  run('add','--force','--',...files)
  if (executable.length) run('update-index','--chmod=+x','--',...executable)
  return run('write-tree').trim()
}

// Read the same rendered templates setup ships, without writing project files.
function preview(before,after,commit,comparison) {
  const instructions={}
  for (const file of ['AGENTS.md','CODING_STANDARDS.md']) {
    const read=dir=>fs.readFileSync(path.join(dir,file),'utf8')
    const original=read(before), target=read(after)
    if (original!==target) instructions[file]={before:original,after:target}
  }
  const tag=(...args)=>git('-C',after,'cat-file',...args,'FETCH_HEAD')
  const notes=tag('-t').trim()==='tag' ? tag('tag').split('\n\n').slice(1).join('\n\n').trim() : ''
  console.log(JSON.stringify({commit,comparison,notes,instructions}))
}

function update(args) {
  const {info,cfg}=verify()
  if (info.source!==official) throw Error('This installation does not track the official repository.')
  const compare=target=>'https://github.com/'+official+'/compare/'+info.release+'...'+target
  if (!args.length || (args.length===1 && args[0]==='--check')) {
    const tags=git('ls-remote','--tags','--refs',remote,'refs/tags/v*').split('\n')
      .map(line=>line.split('refs/tags/')[1]).filter(tag=>version.test(tag)).sort(newer)
    const latest=tags.at(-1)
    if (!latest) throw Error('No official version tags found.')
    console.log('Installed '+info.release+'. Latest tag '+latest+'.')
    if (newer(latest,info.release)>0) console.log('Review '+compare(latest)+
      '\nOn a clean issue branch run harness update '+latest)
    return
  }
  const [tag]=args
  const previewOnly=args.length===2 && args[1]==='--preview'
  if ((!previewOnly && args.length!==1) || !version.test(tag) || newer(tag,info.release)<=0)
    throw Error('Choose a newer release with harness update vX.Y.Z.')
  const head=git('rev-parse','HEAD').trim()
  const initialBranch=git('branch','--show-current').trim()
  const clean=()=>{
    const branch=git('branch','--show-current').trim()
    if (!branch || branch!==initialBranch || branch==='main' || branch==='dev' || git('status','--porcelain') || git('rev-parse','HEAD').trim()!==head)
      throw Error('Use a clean issue branch. Preserve your work before updating.')
  }
  if (!previewOnly) clean()
  const tmp=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'harness-update-'))
  try {
    const before=path.join(tmp,'before'), after=path.join(tmp,'after'), repo=path.join(tmp,'diff.git')
    const old=render(before,info.release,cfg)
    if (!require('node:util').isDeepStrictEqual(info,old)) throw Error('Recorded files differ from the installed release. Inspect the manifest and original tag.')
    const next=render(after,tag,cfg)
    if (next.format!==info.format || next.source!==official) throw Error('Incompatible release. Review migration instructions.')
    if (previewOnly) return preview(before,after,next.commit,compare(tag))
    for (const name of Object.keys(next.files)) {
      const file=physical(name,cfg)
      if (!Object.hasOwn(info.files,name) && regular(file)) throw Error('New package file conflicts with '+file)
    }
    git('init','-q','--bare',repo)
    const base=stageTree(repo,before,old,cfg), target=stageTree(repo,after,next,cfg)
    const patch=git('--git-dir='+repo,'diff','--binary','--no-renames','--no-ext-diff','--no-color','--src-prefix=a/','--dst-prefix=b/',base,target)
    clean()
    const apply=(...flags)=>execFileSync('git',['apply','--index','--whitespace=nowarn',...flags,'-'],{input:patch,stdio:'pipe'})
    apply('--check')
    apply()
    try { verify(true) } catch (err) {
      apply('--reverse')
      throw err
    }
    console.log('Staged '+tag+'. Review git diff --cached and run harness doctor before committing. Nothing was pushed.')
  } finally { fs.rmSync(tmp,{recursive:true,force:true}) }
}
module.exports={physical,verify,update}
