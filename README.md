# solo.nvim

Read one function at a time. `:Solo` puts the current buffer in a centered,
full-screen window, dims everything outside the function under the cursor, and
hides signs, line numbers, diagnostics and the statusline. `:Solo` again (or
`:q`) puts it all back.

Doc comments and decorators count as part of the function. So do test blocks
(`test "..." do`, `it(...)`). Callbacks don't: they belong to the function they
are written in. Functions are found with treesitter, so the filetype needs a
parser. Without one you get the full-screen view with nothing dimmed.

Moving into another function lights that one. Going to a real window closes it.

## Install

```lua
Plug('~/path/to/solo.nvim')
vim.keymap.set('n', '<leader>z', '<cmd>Solo<CR>')
```

Optional, with the defaults:

```lua
require('solo').setup({
  width = 100, -- columns for the code
  dim = 0.35,  -- visibility of the rest of the file, 0 to 1
  rex = true,  -- also zoom the Rex pane, when running inside Rex
})
```

## Tests

    nvim --headless -u NONE -l tests/run.lua

They use the treesitter parsers installed under `stdpath('data')/site`.
