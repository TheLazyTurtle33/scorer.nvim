if vim.g.loaded_scorer then
  return
end
vim.g.loaded_scorer = true

vim.api.nvim_create_user_command('Scorer', function()
  require('scorer.core.suggest').manual()
end, { desc = 'Show next command suggestion' })

vim.api.nvim_create_user_command('ScorerStats', function()
  require('scorer.ui.stats').show()
end, { desc = 'Show command usage stats' })

vim.api.nvim_create_user_command('ScorerGuide', function()
  require('scorer.ui.guide').toggle()
end, { desc = 'Toggle vim guide panel' })

vim.api.nvim_create_user_command('ScorerProgress', function()
  require('scorer.ui.progress').open()
end, { desc = 'Show vim skill progress tree' })

vim.api.nvim_create_user_command('ScorerReset', function(opts)
  require('scorer').reset(opts.bang)
end, { bang = true, desc = 'Reset usage log (! skips the confirmation)' })
