-- Helpers and tests for tests/run.lua.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')

return function(test)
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
  local function dim_marks(b)
    local marks = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(b, vim.api.nvim_create_namespace('solo'), 0, -1,
        { details = true })) do
      if m[4].hl_group == 'SoloDim' then marks[#marks + 1] = { m[2], m[4].end_row } end
    end
    return marks
  end
  local function warned(ctx, needle)
    local list = ctx.notifications
    ctx.notifications, ctx.seen = {}, {}
    eq(1, #list, 'notification count')
    eq(vim.log.levels.WARN, list[1].level, 'notification level')
    eq('solo.nvim: ', tostring(list[1].message):sub(1, 11), 'notification prefix')
    if needle then
      assert(tostring(list[1].message):find(needle, 1, true), 'notification: ' .. tostring(list[1].message))
    end
  end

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
    eq({ { 0, 1 }, { 10, 19 } }, dim_marks(b))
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
  test('quiet.buffer and quiet.editor append their restores to the undo list', function()
    local quiet = require('solo.quiet')
    local b = buf('ruby', RUBY)
    vim.o.ruler = true
    vim.diagnostic.enable(true, { bufnr = b })
    vim.lsp.inlay_hint.enable(true, { bufnr = b })
    local undo = {}
    eq(nil, quiet.buffer(b, undo), 'buffer returns nothing')
    eq(2, #undo, 'buffer appended')
    eq(nil, quiet.editor(undo), 'editor returns nothing')
    eq(true, #undo > 2, 'editor appended')
    for i = #undo, 1, -1 do undo[i]() end
    eq(true, vim.o.ruler); eq(true, vim.diagnostic.is_enabled({ bufnr = b }))
    eq(true, vim.lsp.inlay_hint.is_enabled({ bufnr = b }))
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
    eq(true, vim.wait(200, function() return not require('solo').is_open() end))
    eq(false, require('solo').is_open()); eq(1, #vim.api.nvim_list_wins())
    eq(b, vim.api.nvim_get_current_buf()); eq(8, vim.fn.line('.')); eq(true, vim.wo.number)
  end)
  test(':q after jumping to another file keeps your window options', function()
    buf('ruby', RUBY)
    local other = vim.api.nvim_create_buf(true, false)
    vim.wo.number, vim.wo.signcolumn = true, 'yes'
    at(5); vim.cmd('Solo'); vim.cmd('buffer ' .. other); vim.cmd('quit')
    eq(true, vim.wait(200, function() return not require('solo').is_open() end))
    eq(other, vim.api.nvim_get_current_buf())
    eq(true, vim.wo.number); eq('yes', vim.wo.signcolumn)
  end)
  test('moving to a real window closes solo and keeps you there', function()
    buf('ruby', RUBY); vim.cmd('vsplit')
    local wins = vim.api.nvim_list_wins(); at(5); vim.cmd('Solo')
    vim.api.nvim_set_current_win(wins[2])
    eq(true, vim.wait(200, function() return not require('solo').is_open() end))
    eq(false, require('solo').is_open()); eq(wins[2], vim.api.nvim_get_current_win())
  end)

  test('an error from the parser during open puts everything back', function()
    local b = buf('ruby', RUBY)
    vim.o.ruler = true
    local wins = #vim.api.nvim_list_wins()
    local scope = require('solo.scope')
    local real_find = scope.find
    scope.find = function() error('parser exploded') end
    local ok, err = pcall(function() vim.cmd('Solo') end)
    scope.find = real_find
    eq(false, ok, 'open raised')
    assert(tostring(err):find('parser exploded', 1, true), tostring(err))
    eq(false, require('solo').is_open())
    eq(wins, #vim.api.nvim_list_wins(), 'windows')
    eq(true, vim.diagnostic.is_enabled({ bufnr = b }), 'diagnostics')
    eq(true, vim.o.ruler, 'ruler')
    vim.cmd('Solo')
    eq(true, require('solo').is_open(), 'a later open')
    vim.cmd('Solo')
  end)
  test('an error from illuminate during open puts everything back', function()
    local b = buf('ruby', RUBY)
    vim.o.ruler = true
    local wins = #vim.api.nvim_list_wins()
    package.loaded.illuminate = { is_paused = function() error('illuminate exploded') end }
    local ok, err = pcall(function() vim.cmd('Solo') end)
    package.loaded.illuminate = nil
    eq(false, ok, 'open raised')
    assert(tostring(err):find('illuminate exploded', 1, true), tostring(err))
    eq(false, require('solo').is_open())
    eq(wins, #vim.api.nvim_list_wins(), 'windows')
    eq(true, vim.diagnostic.is_enabled({ bufnr = b }), 'diagnostics')
    eq(true, vim.o.ruler, 'ruler')
    vim.cmd('Solo')
    eq(true, require('solo').is_open(), 'a later open')
    vim.cmd('Solo')
  end)
  test('one failed restore does not stop the others and warns once', function(ctx)
    local b = buf('ruby', RUBY)
    vim.o.ruler = true
    local enable = vim.diagnostic.enable
    vim.diagnostic.enable = function(on, opts)
      if on then error('diagnostics restore failed') end
      return enable(on, opts)
    end
    vim.lsp.inlay_hint.enable(true, { bufnr = b })
    vim.cmd('Solo')
    vim.cmd('Solo')
    vim.diagnostic.enable = enable
    eq(true, vim.o.ruler, 'ruler restored')
    eq(true, vim.lsp.inlay_hint.is_enabled({ bufnr = b }), 'inlay hints restored')
    warned(ctx, 'diagnostics restore failed')
    vim.diagnostic.enable(true, { bufnr = b })
  end)
  test('a buffer that cannot be shown on close does not stop the restores', function(ctx)
    local quiet, wins = require('solo.quiet'), #vim.api.nvim_list_wins()
    buf('ruby', RUBY); vim.o.ruler = true
    at(5); vim.cmd('Solo'); buf('ruby', RUBY)
    local show_buffer = quiet.show_buffer
    quiet.show_buffer = function() error('cannot show') end
    local ok, err = pcall(vim.cmd, 'Solo')
    quiet.show_buffer = show_buffer
    eq(true, ok, tostring(err))
    eq(wins, #vim.api.nvim_list_wins(), 'windows'); eq(true, vim.o.ruler, 'ruler')
    warned(ctx, 'cannot show')
  end)
  test('the augroup is named solo.nvim and is removed on close', function()
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    eq(true, pcall(vim.api.nvim_get_autocmds, { group = 'solo.nvim' }), 'group exists')
    vim.cmd('Solo')
    eq(false, pcall(vim.api.nvim_get_autocmds, { group = 'solo.nvim' }), 'group gone')
  end)

  test('edits outside the lit function redraw the dimming', function()
    local b = buf('ruby', RUBY); at(5); vim.cmd('Solo')
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'added' })
    vim.api.nvim_exec_autocmds('TextChanged', {})
    local marks = dim_marks(b)
    eq(vim.api.nvim_buf_line_count(b) - 1, marks[#marks][2], 'appended line dimmed')
    vim.api.nvim_buf_set_lines(0, -3, -1, false, {})
    vim.api.nvim_exec_autocmds('TextChanged', {})
    marks = dim_marks(b)
    eq(vim.api.nvim_buf_line_count(b) - 1, marks[#marks][2], 'removed lines dimmed')
  end)
  test('between functions the held range moves with edits to its text', function()
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    at(11); moved(); eq({ 2, 10 }, lit())
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { '# new', '# more' })
    at(13)
    vim.api.nvim_exec_autocmds('TextChanged', {})
    eq({ 4, 12 }, lit())
  end)
  test('a deleted held function drops the range', function()
    local b = buf('ruby', RUBY); at(14); vim.cmd('Solo')
    at(16); moved(); eq({ 13, 15 }, lit())
    vim.api.nvim_buf_set_lines(0, 12, 15, false, {})
    vim.api.nvim_exec_autocmds('TextChanged', {})
    eq(nil, lit())
    eq({}, dim_marks(b))
  end)
  test('VimResized resizes the float to a smaller and a larger screen', function()
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    vim.o.columns, vim.o.lines = 80, 30
    vim.api.nvim_exec_autocmds('VimResized', {})
    local cfg = vim.api.nvim_win_get_config(0)
    eq(80, cfg.width, 'narrow width'); eq(29, cfg.height, 'narrow height'); eq(0, cfg.col, 'narrow column')
    vim.o.columns, vim.o.lines = 160, 50
    vim.api.nvim_exec_autocmds('VimResized', {})
    cfg = vim.api.nvim_win_get_config(0)
    eq(100, cfg.width, 'wide width'); eq(49, cfg.height, 'wide height'); eq(30, cfg.col, 'wide column')
  end)
  test('VimResized after the buffer shrank does not error', function()
    local lines = {}
    for i = 1, 40 do lines[i] = 'x' .. i .. ' = 1' end
    vim.list_extend(lines, { 'def a', '  1', '  2', '  3', 'end' })
    buf('ruby', table.concat(lines, '\n')); at(42); vim.cmd('Solo')
    vim.api.nvim_buf_set_lines(0, 0, 10, false, {})
    vim.api.nvim_exec_autocmds('VimResized', {})
    eq({ 31, 35 }, lit())
  end)
  test('a deletion that takes the function and the cursor line drops the range', function()
    local lines = {}
    for i = 1, 40 do lines[i] = 'x' .. i .. ' = 1' end
    vim.list_extend(lines, { 'def a', '  1', 'end' })
    local b = buf('ruby', table.concat(lines, '\n')); at(42); vim.cmd('Solo')
    eq({ 41, 43 }, lit())
    vim.api.nvim_buf_set_lines(0, 30, -1, false, {})
    vim.api.nvim_exec_autocmds('TextChanged', {})
    eq(nil, lit()); eq({}, dim_marks(b))
  end)
  test('a resize centers the function again', function()
    local lines = {}
    for i = 1, 60 do lines[i] = 'x' .. i .. ' = 1' end
    lines[61] = 'def a'
    for i = 62, 79 do lines[i] = '  a' .. i end
    lines[80] = 'end'
    for i = 1, 60 do lines[#lines + 1] = 'y' .. i .. ' = 1' end
    -- On the first line: Neovim keeps a middle line in the middle by itself.
    buf('ruby', table.concat(lines, '\n')); at(61); vim.cmd('Solo')
    eq(52, vim.fn.winsaveview().topline, '39 rows')
    vim.o.lines = 26
    vim.api.nvim_exec_autocmds('VimResized', {})
    eq(59, vim.fn.winsaveview().topline, '25 rows')
  end)
  test('one line into the next function does not recenter', function()
    local lines = {}
    for i = 1, 60 do lines[i] = 'x' .. i .. ' = 1' end
    vim.list_extend(lines, { 'def a', '  1', 'end', 'def b' })
    for i = 1, 12 do lines[#lines + 1] = '  y' .. i end
    lines[#lines + 1] = 'end'
    for i = 1, 60 do lines[#lines + 1] = 'z' .. i .. ' = 1' end
    buf('ruby', table.concat(lines, '\n')); at(63); vim.cmd('Solo')
    local top = vim.fn.winsaveview().topline
    at(64); moved()
    eq({ 64, 77 }, lit())
    eq(top, vim.fn.winsaveview().topline, 'top line')
    at(61); moved(); at(65); moved()
    eq(true, top ~= vim.fn.winsaveview().topline, 'a longer jump does')
  end)
  test('a longer jump into another function centers it', function()
    local lines = { 'def a', '  1', 'end' }
    for i = 1, 30 do lines[#lines + 1] = 'x' .. i .. ' = 1' end
    vim.list_extend(lines, { 'def b', '  2', 'end' })
    buf('ruby', table.concat(lines, '\n')); at(2); vim.cmd('Solo')
    at(35); moved()
    eq({ 34, 36 }, lit())
    eq(true, vim.fn.line('w0') > 1, 'centered')
  end)

  test('setup rejects bad values and unknown keys', function()
    local solo = require('solo')
    local function bad(opts, needle)
      local ok, err = pcall(solo.setup, opts)
      eq(false, ok, 'accepted ' .. vim.inspect(opts))
      eq('solo.nvim: ', tostring(err):sub(1, 11), 'prefix')
      assert(tostring(err):find(needle, 1, true), tostring(err))
    end
    bad({ width = 0 }, 'width'); bad({ width = 1.5 }, 'width'); bad({ width = '10' }, 'width')
    bad({ dim = -0.1 }, 'dim'); bad({ dim = 1.1 }, 'dim'); bad({ dim = '0.5' }, 'dim')
    bad({ rex = 1 }, 'rex')
    bad({ bogus = true }, 'bogus')
    local ok, err = pcall(solo.setup, { bogus = true })
    eq(false, ok)
    for _, name in ipairs({ 'width', 'dim', 'rex' }) do
      assert(tostring(err):find(name, 1, true), tostring(err))
    end
  end)
  test('setup starts from the defaults each time', function()
    local solo = require('solo')
    vim.o.columns = 140
    buf('ruby', RUBY); at(5)
    solo.setup({ width = 60 }); vim.cmd('Solo')
    eq(60, vim.api.nvim_win_get_config(0).width, 'configured width')
    vim.cmd('Solo')
    solo.setup({ dim = 0.5 }); vim.cmd('Solo')
    eq(100, vim.api.nvim_win_get_config(0).width, 'defaults after one option')
    vim.cmd('Solo')
    solo.setup({ width = 80 }); solo.setup(); vim.cmd('Solo')
    eq(100, vim.api.nvim_win_get_config(0).width, 'defaults after setup()')
    vim.cmd('Solo')
  end)
  test('width clamps to a narrow terminal and a rejected setup changes nothing', function()
    local solo = require('solo')
    buf('ruby', RUBY); at(5)
    vim.o.columns = 80
    solo.setup({ width = 60 })
    eq(false, pcall(solo.setup, { width = 0 }))
    vim.cmd('Solo')
    local cfg = vim.api.nvim_win_get_config(0)
    eq(60, cfg.width); eq(10, cfg.col)
    vim.cmd('Solo')
    vim.o.columns = 40
    vim.cmd('Solo')
    cfg = vim.api.nvim_win_get_config(0)
    eq(40, cfg.width); eq(0, cfg.col)
    vim.cmd('Solo')
  end)

  test('inlay hints go off while open and come back', function()
    local b = buf('ruby', RUBY)
    vim.lsp.inlay_hint.enable(true, { bufnr = b })
    eq(true, vim.lsp.inlay_hint.is_enabled({ bufnr = b }))
    at(5); vim.cmd('Solo')
    eq(false, vim.lsp.inlay_hint.is_enabled({ bufnr = b }))
    vim.cmd('Solo')
    eq(true, vim.lsp.inlay_hint.is_enabled({ bufnr = b }))
  end)
  test('a loaded illuminate is paused and resumed', function()
    local calls = {}
    package.loaded.illuminate = {
      is_paused = function() return false end,
      pause = function() calls[#calls + 1] = 'pause' end,
      resume = function() calls[#calls + 1] = 'resume' end,
    }
    buf('ruby', RUBY); at(5); vim.cmd('Solo')
    eq({ 'pause' }, calls)
    vim.cmd('Solo')
    eq({ 'pause', 'resume' }, calls)
    package.loaded.illuminate = nil
  end)
  test('an illuminate that is already paused is not resumed', function()
    local calls = {}
    package.loaded.illuminate = {
      is_paused = function() return true end,
      pause = function() calls[#calls + 1] = 'pause' end,
      resume = function() calls[#calls + 1] = 'resume' end,
    }
    buf('ruby', RUBY); at(5); vim.cmd('Solo'); vim.cmd('Solo')
    eq({}, calls)
    package.loaded.illuminate = nil
  end)
  test('SoloDim blends Normal by dim and is recomputed on ColorScheme', function()
    local solo = require('solo')
    local original = vim.api.nvim_get_hl(0, { name = 'Normal', link = false })
    vim.api.nvim_set_hl(0, 'Normal', { fg = 0x000000, bg = 0xffffff })
    local function color() return vim.api.nvim_get_hl(0, { name = 'SoloDim', link = false }).fg end
    buf('ruby', RUBY); at(5)
    solo.setup({ dim = 0 }); vim.cmd('Solo'); eq(0xffffff, color(), 'dim 0'); vim.cmd('Solo')
    solo.setup({ dim = 0.5 }); vim.cmd('Solo'); eq(0x808080, color(), 'dim 0.5')
    vim.api.nvim_set_hl(0, 'Normal', { fg = 0x000000, bg = 0x0000ff })
    vim.api.nvim_exec_autocmds('ColorScheme', {})
    eq(0x000080, color(), 'after ColorScheme')
    vim.cmd('Solo')
    solo.setup({ dim = 1 }); vim.cmd('Solo'); eq(0, color(), 'dim 1'); vim.cmd('Solo')
    local restore = {}
    if original.fg then restore.fg = original.fg end
    if original.bg then restore.bg = original.bg end
    vim.api.nvim_set_hl(0, 'Normal', restore)
  end)
  test('the other window options while open and after', function()
    buf('ruby', RUBY)
    vim.wo.wrap, vim.wo.list, vim.wo.colorcolumn = false, true, '80'
    vim.wo.cursorline, vim.wo.winhighlight, vim.wo.fillchars = true, 'Normal:Error', 'eob:.'
    at(5); vim.cmd('Solo')
    eq(true, vim.wo.wrap); eq(false, vim.wo.list); eq('', vim.wo.colorcolumn)
    eq(false, vim.wo.cursorline); eq('NormalFloat:Normal', vim.wo.winhighlight); eq('eob: ', vim.wo.fillchars)
    vim.cmd('Solo')
    eq(false, vim.wo.wrap); eq(true, vim.wo.list); eq('80', vim.wo.colorcolumn)
    eq(true, vim.wo.cursorline); eq('Normal:Error', vim.wo.winhighlight); eq('eob:.', vim.wo.fillchars)
  end)
  test('REX_BLOCK with no rex on PATH opens and closes quietly', function(ctx)
    local path = vim.env.PATH
    vim.env.PATH, vim.env.REX_BLOCK = '/nonexistent', 'block:me'
    buf('ruby', RUBY); at(5)
    vim.cmd('Solo')
    eq(true, require('solo').is_open())
    vim.cmd('Solo')
    eq(false, require('solo').is_open())
    vim.env.PATH = path
    eq(0, #ctx.notifications)
  end)
  test('a parser that throws is reported once and returns nil', function(ctx)
    local b = buf('ruby', RUBY)
    local get_parser = vim.treesitter.get_parser
    vim.treesitter.get_parser = function() error('parser broke') end
    local ok, first, last = pcall(require('solo.scope').find, b, 0, 0)
    pcall(require('solo.scope').find, b, 0, 0)
    vim.treesitter.get_parser = get_parser
    eq(true, ok)
    eq(nil, first); eq(nil, last)
    warned(ctx, 'parser broke')
  end)

  local function with_rex(view, fn, opts)
    opts = opts or {}
    local dir = vim.fn.tempname(); vim.fn.mkdir(dir, 'p')
    local log = dir .. '/log'
    vim.fn.writefile({
      '#!/bin/sh',
      'echo "$@" >> ' .. vim.fn.shellescape(log),
      'case "$1" in',
      '  api)',
      '    echo ' .. vim.fn.shellescape(view),
      '    exit ' .. tostring(opts.api_exit or 0),
      '    ;;',
      '  zoom)',
      '    if [ "$3" = "--on" ]; then',
      '      sleep ' .. tostring(opts.on_sleep or 0),
      '      echo "zoom done" >> ' .. vim.fn.shellescape(log),
      '      exit ' .. tostring(opts.on_exit or 0),
      '    fi',
      '    exit ' .. tostring(opts.off_exit or 0),
      '    ;;',
      'esac',
    }, dir .. '/rex')
    vim.fn.setfperm(dir .. '/rex', 'rwxr-xr-x')
    local path, block = vim.env.PATH, vim.env.REX_BLOCK
    vim.env.PATH, vim.env.REX_BLOCK = dir .. ':' .. path, opts.block or 'block:me'
    local function entries() return vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {} end
    local ok, err = pcall(fn, entries, dir)
    vim.env.PATH, vim.env.REX_BLOCK = path, block
    vim.fn.delete(dir, 'rf')
    if not ok then error(err, 0) end
  end
  local function count(lines, pat)
    return #vim.tbl_filter(function(l) return l:find(pat, 1, true) ~= nil end, lines)
  end
  test('rex: zooms the pane, then restores it', function()
    with_rex('{}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return count(log(), 'zoom block:me --on') == 1 end))
      eq(1, count(log(), 'zoom block:me --on')); eq('', vim.v.errmsg)
      vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return count(log(), 'zoom block:me --off') == 1 end))
      eq(1, count(log(), 'zoom block:me --off'))
    end)
  end)
  test('rex: a pane that was already zoomed is left alone', function()
    with_rex('{"tiled_zoomed_block_id": "block:me"}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return #log() >= 1 end))
      vim.cmd('Solo')
      eq(false, vim.wait(200, function() return #log() > 1 end))
      eq(0, count(log(), 'zoom block'))
    end)
  end)
  test('rex: closing before rex answers does not leave the pane zoomed', function()
    with_rex('{}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo'); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return #log() >= 1 end))
      vim.wait(300)
      eq(count(log(), '--on'), count(log(), '--off'))
    end)
  end)
  test('rex: a failed session.view is reported', function(ctx)
    with_rex('{}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return #ctx.notifications > 0 end))
      warned(ctx, 'session.view failed')
      eq(0, count(log(), 'zoom block:me --on'))
      vim.cmd('Solo')
    end, { api_exit = 2 })
  end)
  test('rex: a failed zoom is reported and not undone', function(ctx)
    with_rex('{}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return #ctx.notifications > 0 end))
      warned(ctx, 'zoom failed: exit code 1')
      eq(1, count(log(), 'zoom block:me --on'))
      vim.cmd('Solo')
      eq(false, vim.wait(200, function() return count(log(), '--off') > 0 end))
      eq(0, count(log(), '--off'))
    end, { on_exit = 1 })
  end)
  test('rex: a failed unzoom is reported', function(ctx)
    with_rex('{}', function(log)
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return count(log(), 'zoom done') == 1 end))
      vim.cmd('Solo')
      eq(true, vim.wait(2000, function() return #ctx.notifications > 0 end))
      warned(ctx, 'zoom --off failed: exit code 3')
    end, { off_exit = 3 })
  end)
  test('rex: a rex that disappears while open is reported by close', function(ctx)
    with_rex('{}', function(_, dir)
      local system, finished = vim.system, 0
      vim.system = function(cmd, opts, on_exit)
        return system(cmd, opts, function(result) on_exit(result); finished = finished + 1 end)
      end
      buf('ruby', RUBY); at(5); vim.cmd('Solo')
      local zoomed = vim.wait(2000, function() return finished == 2 end)
      vim.system = system
      eq(true, zoomed, 'zoom finished')
      vim.fn.delete(dir .. '/rex')
      vim.env.PATH = dir -- so an installed rex is not found instead
      local ok, err = pcall(require('solo').close)
      eq(true, ok, tostring(err))
      eq(false, require('solo').is_open())
      eq(true, vim.wait(2000, function() return #ctx.notifications > 0 end))
      warned(ctx, 'zoom --off failed')
    end)
  end)
  test('rex: quitting during a slow zoom sends --off after --on', function()
    with_rex('{}', function(log, dir)
      local script, log_path = dir .. '/child.lua', dir .. '/log'
      vim.fn.writefile({
        'vim.opt.rtp:prepend(' .. string.format('%q', root) .. ')',
        'vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site")',
        'vim.cmd("runtime plugin/solo.lua")',
        'vim.cmd("enew")',
        'vim.api.nvim_buf_set_lines(0, 0, -1, false, { "def a", "  1", "end" })',
        'vim.bo.filetype = "ruby"',
        'vim.cmd("Solo")',
        'local log = ' .. string.format('%q', log_path),
        'local seen = vim.wait(1000, function()',
        '  return vim.fn.filereadable(log) == 1',
        '    and table.concat(vim.fn.readfile(log), "\\n"):find("zoom block:me --on", 1, true) ~= nil',
        'end, 20)',
        'if not seen then vim.cmd("cq") end',
        'vim.cmd("qa!")',
      }, script)
      local done, result = false, nil
      vim.system({
        vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
        '-c', 'luafile ' .. vim.fn.fnameescape(script),
      }, {
        text = true,
        env = { PATH = vim.env.PATH, REX_BLOCK = 'block:me' },
      }, function(r) result, done = r, true end)
      eq(true, vim.wait(5000, function() return done end, 20))
      eq(0, result.code, result.stderr)
      eq(true, vim.wait(2000, function() return count(log(), 'zoom block:me --off') == 1 end))
      local on, done, off
      for i, line in ipairs(log()) do
        if line:find('zoom block:me --on', 1, true) then on = i end
        if line:find('zoom done', 1, true) then done = i end
        if line:find('zoom block:me --off', 1, true) then off = i end
      end
      eq(true, on ~= nil and done ~= nil and off ~= nil and on < done and done < off, vim.inspect(log()))
    end, { on_sleep = 0.3 })
  end)
end
