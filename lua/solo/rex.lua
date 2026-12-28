-- Zooms the Rex pane Neovim runs in, so neighbouring panes go away too.
local M = {}

local function failed(what, result)
  local detail = vim.trim(result.stderr or '')
  if detail == '' then detail = vim.trim(result.stdout or '') end
  if detail == '' then detail = 'exit code ' .. result.code end
  local message = 'solo.nvim: rex ' .. what .. ' failed: ' .. detail
  vim.schedule(function() vim.notify_once(message, vim.log.levels.WARN) end)
end

---@return fun() restore
function M.zoom()
  local block = vim.env.REX_BLOCK
  if not block or vim.fn.executable('rex') == 0 then return function() end end

  local closed, on_pending, zoomed = false, false, false
  -- Detached so it survives Neovim exiting.
  local function unzoom()
    local ok, err = pcall(vim.system, { 'rex', 'zoom', block, '--off' }, { detach = true }, function(result)
      if result.code ~= 0 then failed('zoom --off', result) end
    end)
    if not ok then failed('zoom --off', { code = -1, stderr = tostring(err) }) end
  end
  local function stop()
    if not zoomed then return end
    zoomed = false
    unzoom()
  end

  local function start_zoom()
    on_pending = true
    local ok, err = pcall(vim.system, { 'rex', 'zoom', block, '--on' }, {}, function(result)
      on_pending = false
      if result.code ~= 0 then
        failed('zoom', result)
        return
      end
      zoomed = true
      if closed then stop() end
    end)
    if not ok then
      on_pending = false
      failed('zoom', { code = -1, stderr = tostring(err) })
    end
  end

  local function read_view(view)
    if view.code ~= 0 then
      failed('session.view', view)
      return
    end
    for id in (view.stdout or ''):gmatch('zoomed_block_id"%s*:%s*"([^"]+)"') do
      if id == block then return end
    end
    start_zoom()
  end

  local ok, err = pcall(vim.system, { 'rex', 'api', 'call', '-s', block, 'session.view' },
    { text = true }, function(view)
      if closed then return end
      read_view(view)
    end)
  if not ok then failed('session.view', { code = -1, stderr = tostring(err) }) end

  return function()
    closed = true
    if on_pending and vim.v.exiting ~= vim.NIL then
      vim.wait(1000, function() return not on_pending end, 20)
    end
    if zoomed then
      stop()
    elseif on_pending and vim.v.exiting ~= vim.NIL then
      -- On the way out, a late --on must not leave the pane zoomed.
      unzoom()
    end
  end
end

return M
