'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { randomUUID } = require('node:crypto')

function managedFiles(dir,journal) {
  const target = file => path.join(dir,file)
  const updated = []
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
      const change=[file,after,before]
      if (record && journal) fs.appendFileSync(journal,JSON.stringify(change)+'\n')
      if (after===null) fs.unlinkSync(dest)
      else if (before===null) fs.linkSync(tmp,dest) // create without clobbering a late arrival
      else {
        fs.renameSync(tmp,dest)
        staged=false
      }
      if (record) updated.push(change)
    } finally {
      if (staged) fs.rmSync(tmp,{force:true})
    }
  }
  function rollback(error,changes=updated) {
    const skipped=[]
    for (const [file,written,original] of changes.reverse()) {
      try { if (read(file)!==original) replace(file,written,original,false) }
      catch { skipped.push(file) }
    }
    if (skipped.length) throw Error((error ? error.message+' ' : '')+'Review files left in place after rollback: '+skipped.join(', '))
    if (error) throw error
  }
  return {target,read,replace,rollback}
}
module.exports = {managedFiles}

// Check the versions recorded by setup, then compare the bytes before and after each edit.
if (require.main===module) {
  const [journal,...args]=process.argv.slice(2)
  const {read,replace,rollback}=managedFiles(process.cwd(),journal)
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
