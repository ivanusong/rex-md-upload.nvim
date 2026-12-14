# rex-md-upload.nvim

[简体中文](README.zh-CN.md)

Seamless Markdown file & image uploads for remote Neovim sessions running inside [Rex](https://www.superlogical.com/rex).

## Features

- **Drag & drop + clipboard paste**: When you drop local files into Rex or paste a clipboard image (`Cmd+V`), Rex uploads them to its remote upload directory and pastes the path into the terminal. `rex-md-upload.nvim` intercepts that paste in Markdown buffers, moves the files next to your current document (or a configured directory), and inserts clean Markdown image/attachment links.
- **Safe & predictable**:
  - Supports single and multi-file drops, spaces/Unicode filenames, and CommonMark `<...>` wrapping when needed.
  - Auto-deduplicates filename collisions (`file-1.png`, `file-2.png`).
  - Adjusts Rex's default `0600` file permissions to `0644`.
  - Leaves ordinary text pastes completely untouched.

## Requirements

- Neovim `>= 0.10` (`vim.uv` and `vim.fs`)
- [Rex](https://www.superlogical.com/rex) client & server

## Installation

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "ivanusong/rex-md-upload.nvim",
  ft = "markdown",
  opts = {},
}
```

## Configuration

All options are optional; defaults work out of the box:

```lua
require("rex-md-upload").setup({
  -- Rex remote upload directory (defaults to $XDG_STATE_HOME/rex/uploads)
  upload_dir = vim.fs.normalize(
    (vim.env.XDG_STATE_HOME or (vim.env.HOME .. "/.local/state")) .. "/rex/uploads"
  ),
  -- Filetypes where paste interception is active
  filetypes = { "markdown" },
  -- Destination directory:
  --   nil            -> same directory as the current buffer
  --   "assets"       -> relative subdirectory next to the current buffer
  --   "/abs/path"    -> absolute path
  --   fun(buf_path)  -> dynamic path resolver
  dest_dir = nil,
  -- Extensions formatted as Markdown images `![alt](path)` instead of `[name](path)`
  image_exts = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "ico" },
  -- File mode applied after moving (false to skip chmod)
  file_mode = tonumber("644", 8),
  -- Custom link formatter: fun(ctx: { filename, rel_path, abs_path, is_image }): string
  format = nil,
})
```

## License

[MIT](LICENSE)
