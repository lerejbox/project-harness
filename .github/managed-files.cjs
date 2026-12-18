'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { randomUUID } = require('node:crypto')

function managedFiles(dir) {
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
      if (after===null) fs.unlinkSync(dest)
      else if (before===null) fs.linkSync(tmp,dest) // create without clobbering a late arrival
      else {
        fs.renameSync(tmp,dest)
        staged=false
      }
      if (record) updated.push([file,after,before])
    } finally {
      if (staged) fs.rmSync(tmp,{force:true})
    }
  }
  function rollback(error) {
    const skipped=[]
    for (const [file,written,original] of updated.reverse()) {
      try { replace(file,written,original,false) }
      catch { skipped.push(file) }
    }
    if (skipped.length) throw Error(error.message+' Review files left in place after rollback: '+skipped.join(', '))
    throw error
  }
  return {target,read,replace,rollback}
}
module.exports = {managedFiles}
