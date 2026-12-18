const { readFileSync } = require('node:fs')
const schema = require('./review-declaration.json')
const [source, reviewer, paths, agent] = process.argv.slice(2)
const raw = readFileSync(source)

function reject(message) {
  console.error('bug-review: ' + message)
  process.stderr.write(raw)
  console.error()
  process.exitCode = 1
}

// Both clients receive this schema. Check their replies independently of exit status.
function valid(value, rule) {
  switch (rule.type) {
    case 'object':
      return value !== null && typeof value === 'object' && !Array.isArray(value) &&
        Object.keys(value).length === rule.required.length &&
        rule.required.every(key => Object.hasOwn(value, key) && valid(value[key], rule.properties[key]))
    case 'array': return Array.isArray(value) && value.every(entry => valid(entry, rule.items))
    case 'integer': return Number.isSafeInteger(value) && value > 0
    case 'string': return typeof value === 'string' && value.trim() !== '' &&
      (!rule.enum || rule.enum.includes(value))
  }
  throw Error('Unsupported declaration schema')
}

function report() {
  let review
  try {
    review = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(raw))
  } catch {
    return reject('format error. Expected a JSON declaration.')
  }
  if (agent === 'claude') {
    if (review?.type !== 'result' || review.is_error !== false || review.subtype !== 'success' ||
        Object.hasOwn(review, 'local_command')) return reject('Claude Code returned a failed result.')
    review = review.structured_output
  }
  if (!valid(review, schema)) return reject('format error. Invalid review declaration.')
  if (review.status !== 'complete') return reject('incomplete review. ' + review.reason)
  const reviewed = new Set(review.reviewed_files)
  const changed = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(readFileSync(paths))
  for (const file of changed.split('\0')) {
    if (file && !reviewed.has(file)) return reject('missing changed file: ' + file)
  }
  console.log(review.reason)
  for (const item of review.findings) {
    console.log(item.file + ':' + item.line + ' — ' + item.severity + ' — ' + item.description)
  }
  const count = review.findings.length
  const result = count === 0 ? 'no findings' : count === 1 ? '1 finding' : count + ' findings'
  console.log('bug-review: ' + reviewer + ', ' + result + '.')
}

report()
