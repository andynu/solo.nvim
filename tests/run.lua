-- Run with: nvim --headless -u NONE +'luafile tests/run.lua'
-- Not with -l: Neovim 0.11 and 0.12 can crash on :redraw in that mode.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
vim.opt.rtp:append(vim.fn.stdpath('data') .. '/site') -- compiled parsers
vim.o.columns, vim.o.lines = 140, 40
vim.o.hidden, vim.o.swapfile = true, false
vim.o.shadafile = 'NONE'
vim.env.REX_BLOCK = nil
vim.cmd('runtime plugin/solo.lua')

-- Neovim schedules a startup warning when its log file is not writable.
local startup_notify = vim.notify
vim.notify = function() end
vim.wait(150)
vim.notify = startup_notify

local output = {}
local function write(line) output[#output + 1] = line end
local function finish(passed, failed)
  for _, line in ipairs(output) do io.stdout:write(line, '\n') end
  io.stdout:write(('%d passed, %d failed\n'):format(passed, failed))
  os.exit(failed == 0 and 0 or 1)
end

local ok, cases = xpcall(function() return dofile(root .. '/tests/cases.lua') end, debug.traceback)
if not ok then
  write('FAIL tests/cases.lua: ' .. tostring(cases):gsub('%s*\n%s*', ' | '))
  finish(0, 1)
end

local tests = {}
local ok_load, err_load = xpcall(function()
  cases(function(name, fn) tests[#tests + 1] = { name = name, fn = fn } end)
end, debug.traceback)
if not ok_load then
  write('FAIL tests/cases.lua: ' .. tostring(err_load):gsub('%s*\n%s*', ' | '))
  finish(0, 1)
end
if #tests == 0 then
  write('FAIL no tests ran')
  finish(0, 1)
end

local saved = {
  columns = vim.o.columns, lines = vim.o.lines,
  ruler = vim.o.ruler, showcmd = vim.o.showcmd,
  background = vim.o.background, termguicolors = vim.o.termguicolors,
  number = vim.o.number, signcolumn = vim.o.signcolumn,
  ale_echo_cursor = vim.g.ale_echo_cursor,
  illuminate = package.loaded.illuminate,
  path = vim.env.PATH, rex_block = vim.env.REX_BLOCK,
}

local real_notify, real_notify_once = vim.notify, vim.notify_once

local function reset()
  pcall(require('solo').close)
  vim.cmd('silent! tabonly! | silent! only! | silent! %bwipeout!')
  vim.o.columns, vim.o.lines = saved.columns, saved.lines
  vim.o.ruler, vim.o.showcmd = saved.ruler, saved.showcmd
  vim.o.background, vim.o.termguicolors = saved.background, saved.termguicolors
  vim.o.number, vim.o.signcolumn = saved.number, saved.signcolumn
  vim.g.ale_echo_cursor = saved.ale_echo_cursor
  package.loaded.illuminate = saved.illuminate
  vim.env.PATH = saved.path
  vim.env.REX_BLOCK = saved.rex_block
  require('solo').setup()
end

local passed, failed = 0, 0
for _, case in ipairs(tests) do
  reset()
  local ctx = { notifications = {}, seen = {} }
  vim.notify = function(message, level)
    ctx.notifications[#ctx.notifications + 1] = { message = message, level = level }
  end
  vim.notify_once = function(message, level)
    if ctx.seen[message] then return end
    ctx.seen[message] = true
    ctx.notifications[#ctx.notifications + 1] = { message = message, level = level }
  end
  vim.v.errmsg = ''

  local ok_test, err = xpcall(function() case.fn(ctx) end, debug.traceback)
  vim.wait(20)
  if ok_test and vim.v.errmsg ~= '' then
    ok_test, err = false, 'error in an autocmd or scheduled callback: ' .. vim.v.errmsg
  end
  if ok_test and #ctx.notifications > 0 then
    local first = ctx.notifications[1]
    ok_test, err = false, 'unexpected notification: ' .. tostring(first.message)
  end

  vim.notify, vim.notify_once = real_notify, real_notify_once
  reset()

  if ok_test then
    passed = passed + 1
    write('ok   ' .. case.name)
  else
    failed = failed + 1
    write('FAIL ' .. case.name .. ': ' .. tostring(err):gsub('%s*\n%s*', ' | '))
  end
end

finish(passed, failed)
