-- Read one function at a time: full screen, centered, everything else dimmed.
local scope = require('solo.scope')
local quiet = require('solo.quiet')

local M = {}

local config = {
  width = 100, -- columns for the code
  dim = 0.35,  -- how visible the rest of the file is, 0 (gone) to 1 (normal)
  rex = true,  -- zoom the Rex pane as well, when running inside Rex
}

local ns = vim.api.nvim_create_namespace('solo')
local state -- nil when closed

function M.setup(opts) config = vim.tbl_extend('force', config, opts or {}) end

function M.is_open() return state ~= nil end

-- 1-based {first, last} of the lit lines, nil when nothing is dimmed.
function M.range()
  return state and state.first and { state.first + 1, state.last + 1 } or nil
end

local function set_dim_color()
  local normal = vim.api.nvim_get_hl(0, { name = 'Normal', link = false })
  local dark = vim.o.background == 'dark'
  local fg, bg = normal.fg or (dark and 0xd0d0d0 or 0x303030), normal.bg or (dark and 0 or 0xffffff)
  local color = 0
  for _, place in ipairs({ 0x10000, 0x100, 1 }) do
    local f, b = math.floor(fg / place) % 256, math.floor(bg / place) % 256
    color = color + math.floor(b + (f - b) * config.dim + 0.5) * place
  end
  vim.api.nvim_set_hl(0, 'SoloDim', { fg = color, ctermfg = 'DarkGray' })
end

local function dim()
  local buf = state.buf
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local end_row = vim.api.nvim_buf_line_count(buf) - 1
  local function mark(from, to, to_col)
    vim.api.nvim_buf_set_extmark(buf, ns, from, 0, { end_row = to, end_col = to_col, hl_group = 'SoloDim' })
  end
  if state.first then
    if state.first > 0 then mark(0, state.first, 0) end
    if state.last < end_row then
      mark(state.last + 1, end_row, #vim.api.nvim_buf_get_lines(buf, end_row, end_row + 1, false)[1])
    end
  end
  -- Filler above line 1, so a function at the top of the file can be centered.
  if state.fill > 0 then
    local blank = {}
    for i = 1, state.fill do blank[i] = { { '' } } end
    vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_lines = blank, virt_lines_above = true })
  end
end

local function center()
  local win, height = state.win, vim.api.nvim_win_get_height(state.win)
  local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
  local function rows(from, to)
    local size = vim.api.nvim_win_text_height(win, { start_row = from, end_row = to })
    return size.all - size.fill
  end

  local first, last = state.first or cursor, state.last or cursor
  local above = math.floor((height - rows(first, last)) / 2)
  if above < 0 then
    above = 0
    -- Too tall to fit. Start at its first line unless that hides the cursor.
    if rows(first, cursor) >= height then
      first, above = cursor, math.floor(height / 2)
    end
  end
  local top = first
  while top > 0 and above >= rows(top - 1, top - 1) do
    top = top - 1
    above = above - rows(top, top)
  end
  state.fill = top == 0 and above or 0
  dim()
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ topline = top + 1, topfill = state.fill, leftcol = 0 })
  end)
end

local function update()
  local row, col = unpack(vim.api.nvim_win_get_cursor(state.win))
  row = row - 1
  local first, last = scope.find(state.buf, row, col)
  -- Between functions the last one stays lit, so scrolling past a gap does not
  -- flash the whole file on.
  local entered = first ~= nil and first ~= state.first
  local jumped = math.abs(row - state.row) > 1
  state.row = row
  if first and (entered or last ~= state.last) then
    state.first, state.last = first, last
    dim()
  end
  if entered and jumped then center() end
end

local function geometry()
  local height = math.max(1, vim.o.lines - vim.o.cmdheight)
  local width = math.min(config.width, vim.o.columns)
  local base = { relative = 'editor', row = 0, height = height, border = 'none' }
  return vim.tbl_extend('error', base, { col = 0, width = vim.o.columns }),
    vim.tbl_extend('error', base, { col = math.floor((vim.o.columns - width) / 2), width = width })
end

local function enter_buffer()
  local buf = vim.api.nvim_win_get_buf(state.win)
  if vim.api.nvim_buf_is_valid(state.buf) then vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1) end
  state.buf, state.first, state.last, state.fill = buf, nil, nil, 0
  state.row = vim.api.nvim_win_get_cursor(state.win)[1] - 1
  if not state.buffers[buf] then state.buffers[buf] = quiet.buffer(buf) end
  quiet.window(state.win)
  update()
  center()
end

function M.open()
  if state then return end
  set_dim_color()
  local parent, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local behind, front = geometry()

  local blank = vim.api.nvim_create_buf(false, true)
  vim.bo[blank].bufhidden = 'wipe'
  local backdrop = vim.api.nvim_open_win(blank, false,
    vim.tbl_extend('error', behind, { style = 'minimal', focusable = false, zindex = 39, noautocmd = true }))
  quiet.window(backdrop)

  local win = vim.api.nvim_open_win(buf, true, vim.tbl_extend('error', front, { zindex = 40 }))
  state = { win = win, backdrop = backdrop, parent = parent, buf = buf, buffers = {}, fill = 0, row = 0 }
  state.restore_editor = quiet.editor()
  enter_buffer()

  local group = vim.api.nvim_create_augroup('Solo', { clear = true })
  local function on(event, opts, fn)
    vim.api.nvim_create_autocmd(event, vim.tbl_extend('error', { group = group, callback = fn }, opts))
  end
  local function in_solo() return state and vim.api.nvim_get_current_win() == state.win end
  on({ 'CursorMoved', 'CursorMovedI', 'TextChanged', 'TextChangedI' }, {}, function()
    if in_solo() and vim.api.nvim_get_current_buf() == state.buf then update() end
  end)
  on('BufWinEnter', {}, function()
    if in_solo() and vim.api.nvim_get_current_buf() ~= state.buf then enter_buffer() end
  end)
  on('WinEnter', {}, function()
    -- Popups and pickers are floats and may come and go.
    if vim.api.nvim_win_get_config(0).relative == '' then vim.schedule(M.close) end
  end)
  on('WinClosed', { pattern = tostring(win) }, function()
    state.cursor = vim.api.nvim_win_get_cursor(win)
    vim.schedule(M.close)
  end)
  on('VimResized', {}, function()
    local b, f = geometry()
    vim.api.nvim_win_set_config(state.backdrop, b)
    vim.api.nvim_win_set_config(state.win, f)
    center()
  end)
  on('ColorScheme', {}, set_dim_color)
  on('VimLeavePre', {}, M.close)

  state.restore_rex = config.rex and require('solo.rex').zoom() or function() end
end

function M.close()
  if not state then return end
  local s = state
  state = nil
  vim.api.nvim_del_augroup_by_name('Solo')

  local open = vim.api.nvim_win_is_valid(s.win)
  local cursor = open and vim.api.nvim_win_get_cursor(s.win) or s.cursor
  local leaving = not open or vim.api.nvim_get_current_win() == s.win

  if vim.api.nvim_buf_is_valid(s.buf) then
    vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
    if vim.api.nvim_win_is_valid(s.parent) then
      if vim.api.nvim_win_get_buf(s.parent) ~= s.buf then quiet.show_buffer(s.parent, s.buf) end
      if cursor then pcall(vim.api.nvim_win_set_cursor, s.parent, cursor) end
    end
  end
  for _, win in ipairs({ s.win, s.backdrop }) do
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  if leaving and vim.api.nvim_win_is_valid(s.parent) then vim.api.nvim_set_current_win(s.parent) end

  for _, restore in pairs(s.buffers) do restore() end
  s.restore_editor()
  if s.restore_rex then s.restore_rex() end
end

function M.toggle()
  if state then M.close() else M.open() end
end

return M
