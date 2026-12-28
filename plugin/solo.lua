if vim.g.loaded_solo then return end
vim.g.loaded_solo = true

vim.api.nvim_create_user_command('Solo', function() require('solo').toggle() end,
  { bar = true, desc = 'Read the current function on its own' })
