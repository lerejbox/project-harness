const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
const { execFileSync } = require('node:child_process')

function check(ok, message) {
  if (!ok) throw Error(message)
}

function digest(text) {
  return createHash('sha256').update(text).digest('hex')
}

function read(file) {
  check(fs.lstatSync(file).isFile(), 'Expected a regular file')
  return fs.readFileSync(file, 'utf8')
}

function replace(file, text) {
  const temp = file + '.tmp'
  fs.writeFileSync(temp, text, { flag: 'wx', mode: 0o600 })
  fs.renameSync(temp, file)
}

const slug = /^[a-z][a-z0-9-]*$/
function refresh(folder) {
  const rows = []
  for (const name of fs.readdirSync(folder).sort()) {
    if (!name.endsWith('.md') || !slug.test(name.slice(0, -3))) continue
    rows.push('- [' + name.slice(0, -3) + '](' + name + ') ' + digest(read(path.join(folder, name))))
  }
  const index = path.join(folder, 'INDEX.md')
  if (rows.length) replace(index, rows.join('\n') + '\n')
  else {
    if (fs.existsSync(index)) fs.unlinkSync(index)
    if (!fs.readdirSync(folder).length) fs.rmdirSync(folder)
  }
  return rows.join('\n')
}

function git(...args) {
  return execFileSync('git', args, { encoding: 'utf8' }).trim()
}

function run([command, name, pin, ...args]) {
  const common = git('rev-parse', '--path-format=absolute', '--git-common-dir')
  const folder = path.join(common, 'issue-drafts')
  const lock = folder + '.lock'
  fs.mkdirSync(lock)
  try {
    if (!fs.existsSync(folder)) fs.mkdirSync(folder, { mode: 0o700 })
    check(fs.lstatSync(folder).isDirectory(), 'Invalid draft directory')
    if (command === 'list') return refresh(folder)
    check(name && slug.test(name), 'Use a lowercase draft slug')
    const file = path.join(folder, name + '.md')
    const current = fs.existsSync(file) ? read(file) : null
    check((current === null ? 'new' : digest(current)) === pin, 'Draft changed. Run list and reconcile.')
    check(command === 'save' && !args.length, 'Expected save or list')
    const text = fs.readFileSync(0, 'utf8').replace(/\r\n/g, '\n').trim()
    check(/^[^\n]+\n\n\S/.test(text), 'Supply the title, a blank line and the issue body')
    replace(file, text + '\n')
    refresh(folder)
    return digest(text + '\n')
  } finally {
    fs.rmdirSync(lock)
  }
}

if (require.main === module) {
  try {
    console.log(run(process.argv.slice(2)))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
