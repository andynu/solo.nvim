-- Read one function at a time: full screen, centered, everything else dimmed.
local scope = require('solo.scope')
local quiet = require('solo.quiet')

local M = {}

local DEFAULTS = {
  width = 100, -- columns for the code
  dim = 0.35,  -- how visible the rest of the file is, 0 (gone) to 1 (normal)
  rex = true,  -- zoom the Rex pane as well, when running inside Rex
}
local config = { width = DEFAULTS.width, dim = DEFAULTS.dim, rex = DEFAULTS.rex }

local ns = vim.api.nvim_create_namespace('solo')
local state -- nil when closed

function M.setup(opts)
  opts = opts or {}
  if type(opts) ~= 'table' then error('solo.nvim: options must be a table', 2) end
  for key in pairs(opts) do
    if key ~= 'width' and key ~= 'dim' and key ~= 'rex' then
      error(('solo.nvim: unknown option %s; valid options are width, dim, rex'):format(tostring(key)), 2)
    end
  end

  local next_config = { width = DEFAULTS.width, dim = DEFAULTS.dim, rex = DEFAULTS.rex }
  if opts.width ~= nil then
    if type(opts.width) ~= 'number' or opts.width % 1 ~= 0 or opts.width < 1 then
      error('solo.nvim: width must be a whole number, 1 or more', 2)
    end
    next_config.width = opts.width
  end
  if opts.dim ~= nil then
    if type(opts.dim) ~= 'number' or opts.dim ~= opts.dim or opts.dim < 0 or opts.dim > 1 then
      error('solo.nvim: dim must be a number from 0 to 1', 2)
    end
    next_config.dim = opts.dim
  end
  if opts.rex ~= nil then
    if type(opts.rex) ~= 'boolean' then error('solo.nvim: rex must be a boolean', 2) end
    next_config.rex = opts.rex
  end
  config = next_config
end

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
  local end_row = vim.api.nvim_buf_line_count(buf) - 1
  if state.first and (state.first > end_row or state.last > end_row or state.last < state.first) then
    state.first, state.last = nil, nil
  end
  state.held = nil
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local function mark(from, to, to_col)
    vim.api.nvim_buf_set_extmark(buf, ns, from, 0, { end_row = to, end_col = to_col, hl_group = 'SoloDim' })
  end
  if state.first then
    if state.first > 0 then mark(0, state.first, 0) end
    if state.last < end_row then
      local last_line = vim.api.nvim_buf_get_lines(buf, end_row, end_row + 1, false)[1] or ''
      mark(state.last + 1, end_row, #last_line)
    end
  end
  -- Filler above line 1, so a function at the top of the file can be centered.
  if state.fill > 0 then
    local blank = {}
    for i = 1, state.fill do blank[i] = { { '' } } end
    vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_lines = blank, virt_lines_above = true })
  end
  state.tick = vim.api.nvim_buf_get_changedtick(buf)
end

-- The held range rides along in an extmark, so edits move it with the text.
local function hold()
  state.held = nil
  local count = vim.api.nvim_buf_line_count(state.buf)
  if not state.first or state.first > state.last or state.last >= count then return end
  local line = vim.api.nvim_buf_get_lines(state.buf, state.last, state.last + 1, false)[1] or ''
  state.held = vim.api.nvim_buf_set_extmark(state.buf, ns, state.first, 0,
    { end_row = state.last, end_col = #line })
end

local function held_range()
  if not state.held then return end
  local mark = vim.api.nvim_buf_get_extmark_by_id(state.buf, ns, state.held, { details = true })
  local details = mark[3]
  if not details or details.end_row == nil then return end
  return mark[1], details.end_row, details.end_col
end

local function center()
  local win, height = state.win, vim.api.nvim_win_get_height(state.win)
  local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
  local count = vim.api.nvim_buf_line_count(state.buf)
  local function rows(from, to)
    from = math.max(0, math.min(from, count - 1))
    to = math.max(from, math.min(to, count - 1))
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
  if state.hold and state.first then hold() end
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ topline = top + 1, topfill = state.fill, leftcol = 0 })
  end)
end

local function update()
  local row, col = unpack(vim.api.nvim_win_get_cursor(state.win))
  row = row - 1
  local first, last = scope.find(state.buf, row, col)
  local tick = vim.api.nvim_buf_get_changedtick(state.buf)
  state.hold = first == nil
  -- Between functions the last one stays lit, so scrolling past a gap does not
  -- flash the whole file on.
  local entered = first ~= nil and first ~= state.first
  local jumped = math.abs(row - state.row) > 1
  state.row = row
  if first then
    if entered or last ~= state.last or tick ~= state.tick then
      state.first, state.last = first, last
      dim()
    end
    if entered and jumped then center() end
  elseif tick ~= state.tick then
    if state.held then
      local held, held_last, end_col = held_range()
      local count = vim.api.nvim_buf_line_count(state.buf)
      if held and held_last and held_last >= held and held_last < count
        and not (held == held_last and end_col == 0) then
        state.first, state.last = held, held_last
      else
        state.first, state.last = nil, nil
      end
    end
    dim()
  end
  if not first and state.first and not state.held then hold() end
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
  state.buf, state.first, state.last, state.fill, state.held = buf, nil, nil, 0, nil
  state.tick = nil
  state.row = vim.api.nvim_win_get_cursor(state.win)[1] - 1
  if not state.buffers[buf] then
    state.buffers[buf] = true
    quiet.buffer(buf, state.undo)
  end
  quiet.window(state.win)
  update()
  center()
end

function M.open()
  if state then return end
  state = { buffers = {}, undo = {}, fill = 0, row = 0 }
  local ok, err = pcall(function()
    set_dim_color()
    local parent, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    local behind, front = geometry()

    local blank = vim.api.nvim_create_buf(false, true)
    vim.bo[blank].bufhidden = 'wipe'
    local backdrop = vim.api.nvim_open_win(blank, false,
      vim.tbl_extend('error', behind, { style = 'minimal', focusable = false, zindex = 39, noautocmd = true }))
    state.backdrop = backdrop
    quiet.window(backdrop)

    local win = vim.api.nvim_open_win(buf, true, vim.tbl_extend('error', front, { zindex = 40 }))
    state.win, state.parent, state.buf = win, parent, buf
    quiet.editor(state.undo)

    local group = vim.api.nvim_create_augroup('solo.nvim', { clear = true })
    state.augroup = group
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
      update()
      local b, f = geometry()
      vim.api.nvim_win_set_config(state.backdrop, b)
      vim.api.nvim_win_set_config(state.win, f)
      center()
    end)
    on('ColorScheme', {}, set_dim_color)
    on('VimLeavePre', {}, M.close)

    local restore_rex
    state.undo[#state.undo + 1] = function() if restore_rex then restore_rex() end end
    restore_rex = config.rex and require('solo.rex').zoom() or function() end

    enter_buffer()
  end)
  if not ok then
    M.close()
    error(err, 0)
  end
end

local function close_window(win)
  if win and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
end

function M.close()
  if not state then return end
  local s = state
  state = nil
  if s.augroup then pcall(vim.api.nvim_del_augroup_by_id, s.augroup) end

  local open = s.win and vim.api.nvim_win_is_valid(s.win)
  local cursor = open and vim.api.nvim_win_get_cursor(s.win) or s.cursor
  local leaving = not open or vim.api.nvim_get_current_win() == s.win

  local errors = {}
  local function try(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then errors[#errors + 1] = tostring(err) end
  end

  if s.buf and vim.api.nvim_buf_is_valid(s.buf) then
    vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
    if s.parent and vim.api.nvim_win_is_valid(s.parent) then
      if vim.api.nvim_win_get_buf(s.parent) ~= s.buf then try(quiet.show_buffer, s.parent, s.buf) end
      if cursor then pcall(vim.api.nvim_win_set_cursor, s.parent, cursor) end
    end
  end
  close_window(s.win)
  close_window(s.backdrop)
  if leaving and s.parent and vim.api.nvim_win_is_valid(s.parent) then
    pcall(vim.api.nvim_set_current_win, s.parent)
  end

  for i = #s.undo, 1, -1 do try(s.undo[i]) end
  if #errors > 0 then
    vim.notify('solo.nvim: ' .. table.concat(errors, '\n'), vim.log.levels.WARN)
  end
end

function M.toggle()
  if state then M.close() else M.open() end
end

return M
