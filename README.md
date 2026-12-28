# solo.nvim

Read one function at a time in Neovim.

`:Solo` puts the current buffer in a centered, full-screen window, dims
everything outside the function under the cursor, and hides signs, line
numbers, diagnostics and the statusline. `:Solo` again (or `:q`) puts it all
back. It's [Goyo](https://github.com/junegunn/goyo.vim) and
[Limelight](https://github.com/junegunn/limelight.vim), but for code.

| Before | `:Solo` |
|--------|---------|
| ![Two splits with line numbers and lint warnings](assets/before.png) | ![The same file with one function lit and the rest dimmed](assets/after.png) |

## Install

Needs Neovim 0.11 or later and a treesitter parser for each language you read.
There are no other dependencies.

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'andynu/solo.nvim',
  cmd = 'Solo',
  keys = { { '<leader>z', '<cmd>Solo<CR>', desc = 'Read this function on its own' } },
}
```

[vim-plug](https://github.com/junegunn/vim-plug):

```lua
local Plug = vim.fn['plug#']
vim.call('plug#begin')
Plug('andynu/solo.nvim')
vim.call('plug#end')

vim.keymap.set('n', '<leader>z', '<cmd>Solo<CR>')
```

No key is mapped unless you map one.

## What counts as a function

- Named functions and methods in Ruby, JavaScript, TypeScript, Python, Lua, Go,
  Rust, Java, C, Perl and Bash.
- Doc comments, decorators and attributes directly above belong to the function.
- Test blocks count: `test`, `it`, `specify`, `should`, `setup`, `teardown`,
  `before`, `after`, `around`, `let`, `subject`, `task`, `beforeEach`,
  `afterEach`, `beforeAll` and `afterAll`.
- Callbacks don't. They belong to the function they are written in.

Without a parser you get the full-screen view with nothing dimmed.

## Moving around

- Moving into another function lights that one. A jump of more than one line
  also centers it.
- Between functions, the last one stays lit.
- Going to another file keeps the view open, and you land in that file when you
  close it.
- Going to an ordinary window closes it. Your splits are never rearranged.
- Long lines wrap and folds are opened while Solo is open.
- A function taller than the screen starts at its top line, unless that would
  put the cursor off screen.

ALE's command-line messages and inlay hints are paused while it's open.
[vim-illuminate](https://github.com/RRethy/vim-illuminate) is paused too, if it
is already loaded.

## Configuration

`setup()` is optional. These are the defaults:

```lua
require('solo').setup({
  width = 100, -- columns for the code
  dim = 0.35,  -- visibility of the rest of the file, 0 to 1
  rex = true,  -- also zoom the Rex pane, when running inside the Rex multiplexer
})
```

The Rex option needs `REX_BLOCK` set and `rex` on your PATH. It leaves a pane
that is already zoomed alone.

Without `termguicolors` dimmed text is always dark gray and `dim` has no effect.

See `:help solo.nvim` for the rest.

## Tests

    nvim --headless -u NONE +'luafile tests/run.lua'

Do not run it with `-l`. Neovim 0.11 and 0.12 can crash on `:redraw` in that
mode.

They use the parsers installed under `stdpath('data')/site`, where
nvim-treesitter puts them.

## License

[MIT](LICENSE)
