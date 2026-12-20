const efforts = {
  codex: ['low', 'medium', 'high', 'xhigh', 'max', 'ultra', 'persistent'],
  claude: ['low', 'medium', 'high', 'xhigh', 'max']
}

function validEffort(provider, model, effort) {
  if (typeof provider !== 'string' || !Object.hasOwn(efforts, provider) || typeof model !== 'string' ||
      !/^[a-zA-Z0-9][\w.-]*$/.test(model) || model === 'session') return false
  if (provider === 'claude') {
    if (model.includes('haiku')) return effort === null
    if (['opus', 'sonnet'].includes(model)) return ['low', 'medium', 'high'].includes(effort)
  }
  return efforts[provider].includes(effort)
}

const roles = ['standards', 'issue', 'bug', 'security']

function validateReviewers(map) {
  function exact(record, keys) {
    return record && Object.keys(record).length === keys.length && keys.every(key => Object.hasOwn(record, key))
  }
  if (!exact(map, roles)) throw Error('Set all four reviewer roles.')
  for (const role of roles) {
    const choice = map[role]
    if (choice === null) continue
    if (!exact(choice, ['provider', 'model', 'effort']) ||
        !validEffort(choice.provider, choice.model, choice.effort)) throw Error('Check the ' + role + ' reviewer settings.')
  }
  return map
}

module.exports = {roles, validateReviewers, validEffort}
