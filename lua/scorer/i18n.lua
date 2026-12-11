local M = {}

function M.load()
  local lang = require('scorer.core.config').values.lang
  local ok, loc = pcall(require, 'scorer.locales.' .. lang)
  return ok and loc or require('scorer.locales.en')
end

return M
