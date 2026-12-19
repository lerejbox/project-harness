const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
const { execFileSync } = require('node:child_process')

function check(ok, message) {
  if (!ok) throw Error(message)
}

function digest(name, text) {
  return createHash('sha256').update(name + '\0' + text).digest('hex')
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

const slug = /^(?!index$)[a-z][a-z0-9-]*$/
function refresh(folder) {
  const rows = []
  for (const name of fs.readdirSync(folder).sort()) {
    if (!name.endsWith('.md') || !slug.test(name.slice(0, -3))) continue
    rows.push('- [' + name.slice(0, -3) + '](' + name + ') ' + digest(name, read(path.join(folder, name))))
  }
  const index = path.join(folder, 'INDEX.md')
  if (rows.length) replace(index, rows.join('\n') + '\n')
  else {
    if (fs.existsSync(index)) fs.unlinkSync(index)
    if (!fs.readdirSync(folder).length) fs.rmdirSync(folder)
  }
  return rows.join('\n')
}

function github(flags, input) {
  return execFileSync('gh', flags, { encoding: 'utf8', input, timeout: 60000 }).trim()
}

function publish(gh, file, current, [repo, target, mode, ...extra]) {
  check(repo && /^[\w.-]+\/[\w.-]+$/.test(repo) && target && mode && !extra.length,
    'Expected OWNER/REPO and new LABELS or NUMBER UPDATED_AT|verify')
  const prefix = 'https://github.com/' + repo + '/issues/'
  const separator = current.indexOf('\n\n')
  check(separator > 0 && current.slice(separator).trim(), 'Incomplete draft')
  const title = current.slice(0, separator)
  const body = current.slice(separator).trim()
  const pending = file + '.pending'
  function issue(action, args, input) {
    return gh(['issue', action, ...args, '--repo', 'github.com/' + repo], input)
  }
  function view(number) {
    const live = JSON.parse(issue('view', [number, '--json', 'url,title,body,state,updatedAt']))
    check(live.url === prefix + number && live.state === 'OPEN', 'Check the target issue')
    return live
  }
  function unchanged() {
    check(read(file) === current, 'Draft changed during publication')
  }
  const content = ['--title', title, '--body-file', '-']
  if (target === 'new') {
    check(mode.split(',').every(label => label.trim() && !/[\r\n]/.test(label)), 'Check template labels')
    check(!fs.existsSync(pending), 'Previous creation uncertain. Find the live issue before retrying.')
    for (let limit = 1000; ; limit *= 2) {
      const open = JSON.parse(issue('list', ['--state', 'open', '--limit', String(limit), '--json', 'title']))
      check(!open.some(i => i.title.toLowerCase() === title.toLowerCase()),
        'Check for an existing issue before publishing')
      if (open.length < limit) break
    }
    unchanged()
    // A timeout may follow a successful write. Keep this marker until verified.
    fs.writeFileSync(pending, repo, { flag: 'wx' })
    const url = issue('create', [...content, '--label', mode], body)
    check(url.startsWith(prefix), 'Unexpected issue URL')
    target = url.slice(prefix.length)
  } else if (mode !== 'verify') {
    check(/^[1-9]\d*$/.test(target), 'Expected an issue number')
    const live = view(target)
    check(live.updatedAt === mode, 'Live issue changed. Reconcile before editing.')
    unchanged()
    issue('edit', [target, ...content], body)
  }
  check(/^[1-9]\d*$/.test(target), 'Expected an issue number')
  const live = view(target)
  check(live.title === title && live.body.replace(/\r\n/g, '\n').trim() === body,
    'Published contents differ. Keep the draft and reconcile.')
  unchanged()
  fs.unlinkSync(file)
  if (fs.existsSync(pending)) fs.unlinkSync(pending)
  return live.url
}

module.exports = { run }


function run([command, name, pin, ...args], gh = github, cwd = process.cwd()) {
  const common = execFileSync('git', ['rev-parse', '--path-format=absolute', '--git-common-dir'],
    { cwd, encoding: 'utf8' }).trim()
  const folder = path.join(common, 'issue-drafts')
  const lock = folder + '.lock'
  fs.mkdirSync(lock)
  try {
    if (!fs.existsSync(folder)) fs.mkdirSync(folder, { mode: 0o700 })
    check(fs.lstatSync(folder).isDirectory(), 'Invalid draft directory')
    if (command === 'list') {
      // The index is derived. Never discard a writer's draft temporary file.
      const partial = path.join(folder, 'INDEX.md.tmp')
      if (fs.existsSync(partial)) fs.unlinkSync(partial)
      return refresh(folder)
    }
    check(name && slug.test(name), 'Use a lowercase draft slug')
    const file = path.join(folder, name + '.md')
    const current = fs.existsSync(file) ? read(file) : null
    check((current === null ? 'new' : digest(name + '.md', current)) === pin, 'Draft changed. Run list and reconcile.')
    if (command === 'publish' && current !== null) {
      const url = publish(gh, file, current, args)
      refresh(folder)
      return url
    }
    check(command === 'save' && !args.length, 'Expected save, list or publish')
    const text = fs.readFileSync(0, 'utf8').replace(/\r\n/g, '\n').trim()
    check(/^[^\n]+\n\n\S/.test(text), 'Supply the title, a blank line and the issue body')
    replace(file, text + '\n')
    refresh(folder)
    return digest(name + '.md', text + '\n')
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
