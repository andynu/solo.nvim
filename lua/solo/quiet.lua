-- Silences annotations and remembers what to put back.
local M = {}

local WINDOW = {
  number = false, relativenumber = false, signcolumn = 'no', foldcolumn = '0',
  statuscolumn = '', winbar = '', colorcolumn = '', cursorline = false, cursorcolumn = false,
  list = false, spell = false, foldenable = false, wrap = true, linebreak = true,
  breakindent = true, fillchars = 'eob: ', winhighlight = 'NormalFloat:Normal',
}

local function set(win, options)
  for name, value in pairs(options) do
    vim.api.nvim_set_option_value(name, value, { win = win, scope = 'local' })
  end
end

function M.window(win) set(win, WINDOW) end

-- Neovim hands a window the options last used with a buffer, which for a buffer
-- first opened in solo are solo's. This keeps the window's own.
function M.show_buffer(win, buf)
  local own = {}
  for name in pairs(WINDOW) do own[name] = vim.api.nvim_get_option_value(name, { win = win }) end
  vim.api.nvim_win_set_buf(win, buf)
  set(win, own)
end

---@return fun() restore
function M.buffer(buf)
  local undo = {}
  if vim.diagnostic.is_enabled({ bufnr = buf }) then
    vim.diagnostic.enable(false, { bufnr = buf })
    undo[#undo + 1] = function() vim.diagnostic.enable(true, { bufnr = buf }) end
  end
  if vim.lsp.inlay_hint.is_enabled({ bufnr = buf }) then
    vim.lsp.inlay_hint.enable(false, { bufnr = buf })
    undo[#undo + 1] = function() vim.lsp.inlay_hint.enable(true, { bufnr = buf }) end
  end
  return function()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    for _, fn in ipairs(undo) do fn() end
  end
end

---@return fun() restore
function M.editor()
  local undo = {}
  local ruler, showcmd = vim.o.ruler, vim.o.showcmd
  vim.o.ruler, vim.o.showcmd = false, false
  undo[1] = function() vim.o.ruler, vim.o.showcmd = ruler, showcmd end

  -- ALE repeats the lint message for the cursor line on the command line.
  local echo = vim.g.ale_echo_cursor
  if echo ~= nil then
    vim.g.ale_echo_cursor = 0
    undo[#undo + 1] = function() vim.g.ale_echo_cursor = echo end
  end

  local illuminate = package.loaded['illuminate']
  if illuminate and not illuminate.is_paused() then
    illuminate.pause()
    undo[#undo + 1] = illuminate.resume
  end
  return function()
    for _, fn in ipairs(undo) do fn() end
  end
end

return M
