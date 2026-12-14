# rex-md-upload.nvim

Neovim 与 [Rex](https://rex.sh) 联动的 Markdown 附件上传插件。

## 功能

- **拖拽 & 剪贴板粘贴自动归档**：在 Rex 客户端将本地文件拖入终端，或直接粘贴剪贴板图片（`Cmd+V`）时，Rex 会自动将文件上传到远端临时目录并输入路径；插件拦截后将其移动到当前文档同目录（或自定义目录），并在光标处插入对应的 Markdown 图片/附件链接。
- 支持单文件/多文件批量拖入、含空格及中文文件名、重名自动编号（`-1`, `-2`），普通文本粘贴不受影响。

## 安装（lazy.nvim）

```lua
{
  dir = "~/github/rex-md-upload.nvim",
  ft = "markdown",
  opts = {},
}
```

## 配置项

```lua
require("rex-md-upload").setup({
  -- Rex 上传临时目录，默认 $XDG_STATE_HOME/rex/uploads
  upload_dir = vim.fs.normalize((vim.env.XDG_STATE_HOME or (vim.env.HOME .. "/.local/state")) .. "/rex/uploads"),
  -- 生效的文件类型
  filetypes = { "markdown" },
  -- 附件保存目录：nil 为当前文档同目录；也支持相对路径（如 "assets"）或 fun(buf_path): string
  dest_dir = nil,
  -- 识别为图片的后缀
  image_exts = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "ico" },
  -- 移动后的文件权限（Rex 上传默认 0600）
  file_mode = tonumber("644", 8),
  -- 自定义链接格式：fun(ctx: { filename, rel_path, abs_path, is_image }): string
  format = nil,
})
```
