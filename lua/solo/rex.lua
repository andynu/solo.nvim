-- Zooms the Rex pane Neovim runs in, so neighbouring panes go away too.
local M = {}

---@return fun() restore
function M.zoom()
  local block = vim.env.REX_BLOCK
  if not block or vim.fn.executable('rex') == 0 then return function() end end

  local closed, zoomed = false, false
  -- Detached so it survives Neovim exiting.
  local function unzoom() vim.system({ 'rex', 'zoom', block, '--off' }, { detach = true }) end

  vim.system({ 'rex', 'api', 'call', '-s', block, 'session.view' }, { text = true }, function(view)
    -- Without a readable state there is no telling what to restore.
    if closed or view.code ~= 0 then return end
    for id in view.stdout:gmatch('zoomed_block_id"%s*:%s*"([^"]+)"') do
      if id == block then return end
    end
    vim.system({ 'rex', 'zoom', block, '--on' }, {}, function()
      zoomed = true
      if closed then unzoom() end
    end)
  end)

  return function()
    closed = true
    if zoomed then unzoom() end
  end
end

return M
