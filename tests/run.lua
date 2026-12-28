-- Run with: nvim --headless -u NONE +'luafile tests/run.lua'
-- Not with -l: Neovim 0.11 and 0.12 can crash on :redraw in that mode.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
vim.opt.rtp:append(vim.fn.stdpath('data') .. '/site') -- compiled parsers
vim.o.columns, vim.o.lines = 140, 40
vim.o.hidden, vim.o.swapfile = true, false
vim.env.REX_BLOCK = nil
vim.cmd('runtime plugin/solo.lua')

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  pcall(function() require('solo').close() end)
  vim.cmd('silent! tabonly! | silent! only! | silent! %bwipeout!')
  if ok then passed = passed + 1 else failed = failed + 1 end
  print((ok and 'ok   ' or 'FAIL ') .. name .. (ok and '' or '\n' .. err))
end
local function eq(want, got, what)
  if not vim.deep_equal(want, got) then
    error((what or 'value') .. ': want ' .. vim.inspect(want) .. ', got ' .. vim.inspect(got), 2)
  end
end
local function buf(ft, text)
  vim.cmd('enew')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, '\n'))
  vim.bo.filetype = ft
  return vim.api.nvim_get_current_buf()
end
local function at(row, col) vim.api.nvim_win_set_cursor(0, { row, col or 0 }) end
local function moved() vim.api.nvim_exec_autocmds('CursorMoved', {}) end
-- 1-based {first, last} of the function at a 1-based row
local function find(b, row, col)
  local first, last = require('solo.scope').find(b, row - 1, col or 0)
  return first and { first + 1, last + 1 } or nil
end
local function lit() return require('solo').range() end

local RUBY = table.concat({
  'class A',             -- 1
  '  # doc',             -- 2
  '  # more',            -- 3
  '  def a(x)',          -- 4
  '    y = x',           -- 5
  '',                    -- 6
  '    if y',            -- 7
  '      y =~ /b/',      -- 8
  '    end',             -- 9
  '  end',               -- 10
  '',                    -- 11
  '  X = 1 # trailing',  -- 12
  '  def self.b',        -- 13
  '    2',               -- 14
  '  end',               -- 15
  '',                    -- 16
  '  test "it" do',      -- 17
  '    assert true',     -- 18
  '  end',               -- 19
  'end',                 -- 20
}, '\n')

test('ruby: whole method from any line in it, blank lines included', function()
  local b = buf('ruby', RUBY)
  for _, row in ipairs({ 2, 3, 4, 5, 6, 7, 8, 9, 10 }) do eq({ 2, 10 }, find(b, row), 'row ' .. row) end
end)
test('ruby: cursor inside an injected regex still finds the method', function()
  eq({ 2, 10 }, find(buf('ruby', RUBY), 8, 12))
end)
test('ruby: a line that is entirely another language still finds the method', function()
  eq({ 1, 5 }, find(buf('ruby', 'def a\n  <<~HTML\n    <p>hi</p>\n  HTML\nend'), 3, 6))
end)
test('ruby: a trailing comment on the line above is not a doc comment', function()
  eq({ 13, 15 }, find(buf('ruby', RUBY), 14))
end)
test('ruby: test blocks count as functions', function()
  eq({ 17, 19 }, find(buf('ruby', RUBY), 18, 6))
end)
test('ruby: class body is not a function', function()
  local b = buf('ruby', RUBY)
  for _, row in ipairs({ 1, 11, 12, 16, 20 }) do eq(nil, find(b, row), 'row ' .. row) end
end)
test('ruby: an ordinary block belongs to its method', function()
  eq({ 1, 5 }, find(buf('ruby', 'def a\n  b.each do |x|\n    x\n  end\nend'), 3, 4))
end)
test('javascript: named arrows yes, callbacks no', function()
  local b = buf('javascript', 'const f = () => {\n  a.map((x) => {\n    return x\n  })\n}\nit("x", () => {\n  1\n})')
  eq({ 1, 5 }, find(b, 3, 4))
  eq({ 6, 8 }, find(b, 7, 2))
end)
test('python: decorators included, nested function wins', function()
  local b = buf('python', '@dec\ndef f():\n    x = 1\n    def g():\n        pass\n    return g')
  eq({ 1, 6 }, find(b, 3, 4))
  eq({ 4, 5 }, find(b, 5, 8))
end)
test('typescript, c', function()
  eq({ 2, 4 }, find(buf('typescript', 'class A {\n  h = (x: number) => {\n    return x\n  }\n}'), 3, 4), 'typescript')
  eq({ 1, 3 }, find(buf('c', 'int a(void) {\n  return 1;\n}'), 2, 2), 'c')
end)
test('lua, go, rust, bash, java, perl', function()
  eq({ 1, 3 }, find(buf('lua', 'M.b = function()\n  x()\nend'), 2, 2), 'lua')
  eq({ 1, 3 }, find(buf('go', 'func (x T) b() {\n\tc()\n}'), 2, 1), 'go')
  eq({ 1, 5 }, find(buf('rust', '/// doc\n#[test]\nfn a() {\n  b();\n}'), 4, 2), 'rust')
  eq({ 1, 3 }, find(buf('bash', 'a() {\n  ls\n}'), 2, 2), 'bash')
  eq({ 2, 4 }, find(buf('java', 'class A {\n  void m() {\n    b();\n  }\n}'), 3, 4), 'java')
  eq({ 1, 3 }, find(buf('perl', 'sub a {\n  1;\n}'), 2, 2), 'perl')
end)
test('no parser: nil, and :Solo still opens', function()
  local b = buf('nosuchft', 'hello')
  eq(nil, find(b, 1))
  vim.cmd('Solo')
  eq(true, require('solo').is_open())
end)

test(':Solo can be followed by another command', function()
  buf('ruby', RUBY); at(5); vim.cmd('Solo | let g:after_solo = 1')
  eq(true, require('solo').is_open()); eq(1, vim.g.after_solo)
end)
test('toggle hides splits under a full-screen float and leaves the layout alone', function()
  buf('ruby', RUBY); vim.cmd('vsplit | split')
  local before, parent = vim.fn.winlayout(), vim.api.nvim_get_current_win()
  at(5); vim.cmd('Solo')
  local cfg = vim.api.nvim_win_get_config(0)
  eq('editor', cfg.relative); eq(100, cfg.width); eq(20, cfg.col); eq(39, cfg.height)
  eq({ 2, 10 }, lit())
  vim.cmd('Solo')
  eq(before, vim.fn.winlayout()); eq(parent, vim.api.nvim_get_current_win())
  eq(3, #vim.api.nvim_list_wins(), 'windows left')
end)
test('the function is centered vertically, even at the top of a file', function()
  local lines = {}
  for i = 1, 60 do lines[i] = 'x' .. i .. ' = 1' end
  vim.list_extend(lines, { 'def a', '  1', '  2', '  3', 'end' })
  for i = 1, 60 do lines[#lines + 1] = 'y' .. i .. ' = 1' end
  buf('ruby', table.concat(lines, '\n')); at(62); vim.cmd('Solo'); vim.cmd('redraw')
  eq(18, vim.fn.screenpos(0, 61, 1).row, 'mid-file')
  vim.cmd('Solo')
  buf('ruby', 'def a\n  1\n  2\n  3\nend'); at(2); vim.cmd('Solo'); vim.cmd('redraw')
  eq(18, vim.fn.screenpos(0, 1, 1).row, 'top of file')
end)
test('a function taller than the screen starts at the top, cursor unmoved', function()
  local lines = { '', '', 'def a' }
  for i = 1, 90 do lines[#lines + 1] = '  x' .. i end
  lines[#lines + 1] = 'end'
  buf('ruby', table.concat(lines, '\n')); at(5); vim.cmd('Solo'); vim.cmd('redraw')
  eq(3, vim.fn.line('w0')); eq(5, vim.fn.line('.'))
  vim.cmd('Solo'); at(80); vim.cmd('Solo'); vim.cmd('redraw')
  eq(80, vim.fn.line('.')); eq(true, vim.fn.line('w0') <= 80 and vim.fn.line('w$') >= 80)
end)
test('the lit range follows the cursor and holds between functions', function()
  buf('ruby', RUBY); at(5); vim.cmd('Solo')
  at(11); moved(); eq({ 2, 10 }, lit(), 'gap')
  at(14); moved(); eq({ 13, 15 }, lit(), 'next')
end)
test('the lit range follows edits', function()
  buf('ruby', RUBY); at(5); vim.cmd('Solo')
  vim.api.nvim_buf_set_lines(0, 4, 4, false, { '    z = 1', '    w = 1' })
  vim.api.nvim_exec_autocmds('TextChanged', {})
  eq({ 2, 12 }, lit())
end)
test('dimming covers exactly the lines outside the function', function()
  local b = buf('ruby', RUBY); at(5); vim.cmd('Solo')
  local dim = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(b, vim.api.nvim_create_namespace('solo'), 0, -1, { details = true })) do
    if m[4].hl_group == 'SoloDim' then dim[#dim + 1] = { m[2], m[4].end_row } end
  end
  eq({ { 0, 1 }, { 10, 19 } }, dim)
end)
test('clutter goes away and comes back', function()
  local b = buf('ruby', RUBY)
  local win = vim.api.nvim_get_current_win()
  vim.wo.number, vim.wo.signcolumn, vim.o.ruler = true, 'yes', true
  vim.g.ale_echo_cursor = 1
  vim.diagnostic.set(vim.api.nvim_create_namespace('t'), b, { { lnum = 4, col = 0, message = 'cop', severity = 1 } })
  at(5); vim.cmd('Solo')
  eq(false, vim.wo.number); eq('no', vim.wo.signcolumn); eq(false, vim.o.ruler)
  eq(false, vim.diagnostic.is_enabled({ bufnr = b })); eq(0, vim.g.ale_echo_cursor)
  vim.cmd('Solo')
  eq(win, vim.api.nvim_get_current_win())
  eq(true, vim.wo.number); eq('yes', vim.wo.signcolumn); eq(true, vim.o.ruler)
  eq(true, vim.diagnostic.is_enabled({ bufnr = b })); eq(1, vim.g.ale_echo_cursor)
  eq({}, vim.api.nvim_buf_get_extmarks(b, vim.api.nvim_create_namespace('solo'), 0, -1, {}))
end)
test('diagnostics you had already turned off stay off', function()
  local b = buf('ruby', RUBY); vim.diagnostic.enable(false, { bufnr = b })
  at(5); vim.cmd('Solo'); vim.cmd('Solo')
  eq(false, vim.diagnostic.is_enabled({ bufnr = b }))
end)
test('jumping to another file stays in solo and lands there on exit', function()
  local a = buf('ruby', RUBY)
  local other = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(other, 0, -1, false, { 'x = 1', 'def z', '  1', 'end' })
  vim.bo[other].filetype = 'ruby'
  vim.wo.number = true; at(5); vim.cmd('Solo')
  vim.cmd('buffer ' .. other); at(3); moved()
  eq({ 2, 4 }, lit()); eq(false, vim.wo.number)
  eq(false, vim.diagnostic.is_enabled({ bufnr = other }))
  vim.cmd('Solo')
  eq(other, vim.api.nvim_get_current_buf()); eq(3, vim.fn.line('.')); eq(true, vim.wo.number)
  for _, b in ipairs({ a, other }) do eq(true, vim.diagnostic.is_enabled({ bufnr = b })) end
end)
test(':q leaves solo, not the file', function()
  local b = buf('ruby', RUBY); vim.wo.number = true; at(5); vim.cmd('Solo'); at(8); vim.cmd('quit')
  vim.wait(200, function() return not require('solo').is_open() end)
  eq(false, require('solo').is_open()); eq(1, #vim.api.nvim_list_wins())
  eq(b, vim.api.nvim_get_current_buf()); eq(8, vim.fn.line('.')); eq(true, vim.wo.number)
end)
test(':q after jumping to another file keeps your window options', function()
  buf('ruby', RUBY)
  local other = vim.api.nvim_create_buf(true, false)
  vim.wo.number, vim.wo.signcolumn = true, 'yes'
  at(5); vim.cmd('Solo'); vim.cmd('buffer ' .. other); vim.cmd('quit')
  vim.wait(200, function() return not require('solo').is_open() end)
  eq(other, vim.api.nvim_get_current_buf())
  eq(true, vim.wo.number); eq('yes', vim.wo.signcolumn)
end)
test('moving to a real window closes solo and keeps you there', function()
  buf('ruby', RUBY); vim.cmd('vsplit')
  local wins = vim.api.nvim_list_wins(); at(5); vim.cmd('Solo')
  vim.api.nvim_set_current_win(wins[2])
  vim.wait(200, function() return not require('solo').is_open() end)
  eq(false, require('solo').is_open()); eq(wins[2], vim.api.nvim_get_current_win())
end)

local function with_rex(view, fn)
  local dir = vim.fn.tempname(); vim.fn.mkdir(dir, 'p')
  local log = dir .. '/log'
  vim.fn.writefile({ '#!/bin/sh', 'echo "$@" >> ' .. log, 'case "$1" in api) echo \'' .. view .. '\';; esac' }, dir .. '/rex')
  vim.fn.setfperm(dir .. '/rex', 'rwxr-xr-x')
  local path = vim.env.PATH
  vim.env.PATH, vim.env.REX_BLOCK = dir .. ':' .. path, 'block:me'
  local ok, err = pcall(fn, function() return vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {} end)
  vim.env.PATH, vim.env.REX_BLOCK = path, nil
  if not ok then error(err, 0) end
end
local function count(lines, pat)
  return #vim.tbl_filter(function(l) return l:find(pat, 1, true) ~= nil end, lines)
end
test('rex: zooms the pane, then restores it', function()
  with_rex('{}', function(log)
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    vim.v.errmsg = ''
    vim.wait(2000, function() return count(log(), 'zoom block:me --on') == 1 end); vim.wait(100)
    eq(1, count(log(), 'zoom block:me --on')); eq('', vim.v.errmsg)
    vim.cmd('Solo')
    vim.wait(2000, function() return count(log(), 'zoom block:me --off') == 1 end)
    eq(1, count(log(), 'zoom block:me --off'))
  end)
end)
test('rex: a pane that was already zoomed is left alone', function()
  with_rex('{"tiled_zoomed_block_id": "block:me"}', function(log)
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    vim.wait(2000, function() return #log() == 1 end); vim.wait(150); vim.cmd('Solo'); vim.wait(150)
    eq(0, count(log(), 'zoom block'))
  end)
end)
test('rex: closing before rex answers does not leave the pane zoomed', function()
  with_rex('{}', function(log)
    buf('ruby', RUBY); at(5); vim.cmd('Solo'); vim.cmd('Solo'); vim.wait(300)
    eq(count(log(), '--on'), count(log(), '--off'))
  end)
end)

print(('\n%d passed, %d failed'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
