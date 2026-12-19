'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { randomUUID } = require('node:crypto')

function managedFiles(dir,journal) {
  const target = file => path.join(dir,file)
  const updated = []
  function remember(change) {
    if (journal) fs.appendFileSync(journal,JSON.stringify(change)+'\n')
    updated.push(change)
  }
  const identity=info=>info && [info.dev,info.ino].join(':')
  const directory=file=>identity(fs.lstatSync(file,{throwIfNoEntry:false,bigint:true}))
  // Package clients can empty an environment before failing. Keep the owned
  // directory intact and run the client at the final path in a fresh directory.
  function reserve(folder,owned,storage) {
    const dest=target(folder)
    const backup=path.join(storage,'previous-'+folder)
    const next=fs.mkdtempSync(path.join(storage,'next-'))
    if (directory(dest)!==identity(owned)) throw Error('Review changes to '+folder)
    remember([folder,{backup,id:directory(next)},identity(owned)])
    fs.renameSync(dest,backup)
    fs.renameSync(next,dest)
  }
  function restore(folder,{backup,id},original) {
    const dest=target(folder)
    const current=directory(dest)
    if (current===original) return
    if (directory(backup)!==original || (current && current!==id)) throw Error('Changed environment')
    if (current) fs.renameSync(dest,backup+'.partial')
    fs.renameSync(backup,dest)
  }
  function read(file) {
    const info=fs.lstatSync(target(file),{throwIfNoEntry:false})
    if (!info) return null
    if (!info.isFile() || info.nlink!==1) throw Error('Expected a regular file at '+file)
    return fs.readFileSync(target(file),'utf8')
  }
  function replace(file,before,after,record=true) {
    const dest=target(file)
    const tmp=dest+'.'+randomUUID()
    let staged=false
    try {
      if (after!==null && after!==before) {
        const mode=before===null ? undefined : fs.lstatSync(dest).mode
        if (mode!==undefined && !(mode&0o222)) throw Error('Cannot update read-only '+file+'.')
        try {
          fs.writeFileSync(tmp,after,{flag:'wx',mode})
          staged=true
        } catch (err) {
          staged=err.code!=='EEXIST'
          throw err
        }
        if (mode!==undefined) fs.chmodSync(tmp,mode)
      }
      if (read(file)!==before) throw Error('Review concurrent changes to '+file)
      if (before===after) return
      // The installer can fail after this process returns. Record both versions
      // before publishing so recovery never overwrites a later edit.
      if (record) remember([file,after,before])
      if (after===null) fs.unlinkSync(dest)
      else if (before===null) fs.linkSync(tmp,dest) // create without clobbering a late arrival
      else {
        fs.renameSync(tmp,dest)
        staged=false
      }
    } finally {
      if (staged) fs.rmSync(tmp,{force:true})
    }
  }
  function rollback(error,changes=updated) {
    const skipped=[]
    for (const [file,written,original] of changes.reverse()) {
      try {
        if (written?.backup) restore(file,written,original)
        else if (read(file)!==original) replace(file,written,original,false)
      } catch { skipped.push(written?.backup || file) }
    }
    if (skipped.length) throw Error((error ? error.message+' ' : '')+'Review files left in place after rollback: '+skipped.join(', '))
    if (error) throw error
  }
  return {target,read,replace,reserve,remember,rollback}
}
module.exports = {managedFiles}

// Check the versions recorded by setup, then compare the bytes before and after each edit.
if (require.main===module) {
  const [journal,...args]=process.argv.slice(2)
  const {read,replace,remember,rollback}=managedFiles(process.cwd(),journal)
  const {execFileSync}=require('node:child_process')
  function edit(file,version,plan) {
    const before=read(file)
    const current=before===null ? 'absent' :
      execFileSync('git',['hash-object','--no-filters','--stdin'],{input:before,encoding:'utf8'}).trim()
    if (current!==version) throw Error(file+' changed during setup. Review your edits before retrying.')
    return {file,before,after:plan==='-' ? null : fs.readFileSync(plan,'utf8')}
  }
  try {
    if (args[0]==='--rollback') {
      const changes=fs.readFileSync(journal,'utf8').split('\n').filter(Boolean).map(line=>JSON.parse(line))
      return rollback(null,changes)
    }
    if (args[0]==='--record') {
      const {file,before,after}=edit(...args.slice(1))
      return remember([file,after,before])
    }
    const edits=[]
    while (args.length) edits.push(edit(...args.splice(0,3)))
    try {
      for (const {file,before,after} of edits) replace(file,before,after)
      for (const {file,after} of edits)
        if (read(file)!==after) throw Error('Review concurrent changes to '+file)
    } catch (error) { rollback(error) }
  } catch (error) {
    console.error(error.code ? 'Check file access for the setup changes.' : error.message)
    process.exitCode=1
  }
}
