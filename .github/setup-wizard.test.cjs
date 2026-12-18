'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const {spawnSync} = require('node:child_process')
const file = require('node:path').join(__dirname, 'setup-wizard.cjs')

function choose(input, args = ['new','v9.8.7','field-notes','','main']) {
  return spawnSync(process.execPath, [file, ...args], {
    input: input.join('\n') + '\n', encoding: 'utf8', timeout: 5000
  })
}

test('one approval produces an explicit, editable plan for a new project', () => {
  const r = choose(['', 'Keep field notes.', '2', '', '4', '', '3', '2', 'yes'])
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stderr, /Optional skills[\s\S]*Review your choices[\s\S]*retro/)
  assert.match(r.stderr, /v9.8.7/)
  assert.match(r.stderr, /one commit[\s\S]*Check/)
  assert.match(r.stdout, /^agents=codex$/m)
  assert.match(r.stdout, /^skills=retro$/m)
  assert.match(r.stdout, /^name=field-notes$/m)
  assert.match(r.stdout, /^description=Keep field notes\.$/m)
  assert.match(r.stdout, /^reviewer_codex=session$/m)
  const policy = JSON.parse(r.stdout.match(/^requested_policy=(.*)$/m)[1])
  assert.deepEqual(policy.languages, [])
  assert.deepEqual(policy.boundaries ?? [], [])
  assert.equal(policy.commit, false)
})
