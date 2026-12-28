-- Finds the lines of the function around a position. Rows are 0-based.
local M = {}

local FUNCTIONS = {
  method = true, singleton_method = true,                                 -- ruby
  function_declaration = true, generator_function_declaration = true,     -- js, lua, go
  method_definition = true,                                               -- js
  method_declaration = true, constructor_declaration = true,              -- go, java
  function_item = true,                                                   -- rust
  subroutine_declaration_statement = true,                                -- perl
}

-- Function values count only when something names them, so a callback stays
-- part of the function it is written in.
local VALUES = { arrow_function = true, function_expression = true, function_definition = true }
local NAMING_PARENTS = {
  variable_declarator = true, pair = true, assignment_expression = true,  -- js
  field_definition = true, public_field_definition = true,                -- js, ts
  expression_list = true, field = true,                                   -- lua
}

-- Calls whose block reads as a function: tests, hooks, rake tasks.
local BLOCK_CALLS = {
  test = true, it = true, specify = true, should = true, setup = true, teardown = true,
  before = true, after = true, around = true, let = true, subject = true, task = true,
  beforeEach = true, afterEach = true, beforeAll = true, afterAll = true,
}

local function callee(node, field, buf)
  local name = node:field(field)[1]
  return name and vim.treesitter.get_node_text(name, buf)
end

local function is_function(node, buf)
  local kind, parent = node:type(), node:parent()
  if FUNCTIONS[kind] then
    return true
  elseif VALUES[kind] then
    if node:field('name')[1] or node:field('declarator')[1] then
      return true -- python, bash, c
    end
    return parent ~= nil and NAMING_PARENTS[parent:type()] == true
  elseif kind == 'call' then
    return node:field('block')[1] ~= nil and not node:field('receiver')[1]
      and BLOCK_CALLS[callee(node, 'method', buf)] == true
  elseif kind == 'call_expression' and BLOCK_CALLS[callee(node, 'function', buf)] then
    for arg in (node:field('arguments')[1] or node):iter_children() do
      if VALUES[arg:type()] then return true end
    end
  end
  return false
end

local function indent_of(buf, row)
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  return line and line:find('%S') and line:find('%S') - 1
end

-- Comments and attributes that have the line to themselves.
local function is_lead_line(buf, row)
  local col
  if row >= 0 then col = indent_of(buf, row) end
  local node = col and vim.treesitter.get_node({ bufnr = buf, pos = { row, col } })
  while node do
    if node:type():find('comment') or node:type() == 'attribute_item' then return true end
    node = node:parent()
  end
  return false
end

local function enclosing(buf, row, col)
  -- The host tree comes first: a node inside an injected tree (a regex, say)
  -- has no path up to the function around it.
  for _, ignore in ipairs({ true, false }) do
    local node = vim.treesitter.get_node({ bufnr = buf, pos = { row, col }, ignore_injections = ignore })
    while node do
      if is_function(node, buf) then
        local parent = node:parent()
        if parent and parent:type() == 'decorated_definition' then node = parent end
        local first, _, last, last_col = node:range()
        if last_col == 0 and last > first then last = last - 1 end
        while is_lead_line(buf, first - 1) do first = first - 1 end
        return first, last
      end
      node = node:parent()
    end
  end
end

local function search(buf, row, col)
  local parser = vim.treesitter.get_parser(buf, nil, { error = false })
  if not parser then return end
  parser:parse({ row, row + 1 })

  local first, last = enclosing(buf, row, col)
  if first then return first, last end

  -- Indentation and trailing comments sit outside the node they belong to.
  local indent = indent_of(buf, row)
  if not indent then return end
  first, last = enclosing(buf, row, indent)
  if first then return first, last end

  -- On a doc comment: use the function right below it.
  local below = row
  while is_lead_line(buf, below) do below = below + 1 end
  indent = below > row and indent_of(buf, below)
  if indent then
    first, last = enclosing(buf, below, indent)
    if first and first <= row then return first, last end
  end
end

---@return integer? first, integer? last
function M.find(buf, row, col)
  local ok, first, last = pcall(search, buf, row, col)
  if not ok then
    vim.notify_once('solo.nvim: treesitter: ' .. tostring(first), vim.log.levels.WARN)
    return
  end
  return first, last
end

return M
