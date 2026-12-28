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

-- Each restore is its own entry, so one that fails cannot stop another, and goes
-- on the list before the change it reverses.
function M.buffer(buf, undo)
  for _, feature in ipairs({ vim.diagnostic, vim.lsp.inlay_hint }) do
    if feature.is_enabled({ bufnr = buf }) then
      undo[#undo + 1] = function()
        if vim.api.nvim_buf_is_valid(buf) then feature.enable(true, { bufnr = buf }) end
      end
      feature.enable(false, { bufnr = buf })
    end
  end
end

function M.editor(undo)
  local ruler, showcmd = vim.o.ruler, vim.o.showcmd
  undo[#undo + 1] = function() vim.o.ruler, vim.o.showcmd = ruler, showcmd end
  vim.o.ruler, vim.o.showcmd = false, false

  -- ALE repeats the lint message for the cursor line on the command line.
  local echo = vim.g.ale_echo_cursor
  if echo ~= nil then
    undo[#undo + 1] = function() vim.g.ale_echo_cursor = echo end
    vim.g.ale_echo_cursor = 0
  end

  local illuminate = package.loaded['illuminate']
  if illuminate and not illuminate.is_paused() then
    undo[#undo + 1] = illuminate.resume
    illuminate.pause()
  end
end

return M
