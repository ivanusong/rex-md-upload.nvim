# rex-md-upload.nvim

[English](README.md)

Neovim 与 [Rex](https://www.superlogical.com/rex) 联动的 Markdown 附件上传插件。

## 功能

- **拖拽 & 剪贴板粘贴自动归档**：在 Rex 客户端将本地文件拖入终端，或直接粘贴剪贴板图片（`Cmd+V`）时，Rex 会自动将文件上传到远端临时目录并输入路径；插件在 Markdown buffer 中拦截该路径，将文件移动到当前文档同目录（或自定义目录），并在光标处插入对应的 Markdown 图片/附件链接。
- **安全且无副作用**：
  - 支持单文件/多文件批量拖入、含空格与中文文件名（含空格/括号时自动使用 CommonMark `<...>` 语法）。
  - 同名文件自动编号（`file-1.png`、`file-2.png`），不覆盖已有文件。
  - 自动将 Rex 默认的 `0600` 权限调整为 `0644`。
  - 仅在全部粘贴内容均为 Rex 上传文件时拦截，普通文本粘贴完全不受影响。

## 环境要求

- Neovim `>= 0.10`
- [Rex](https://www.superlogical.com/rex) 客户端与服务端

## 安装

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "ivanusong/rex-md-upload.nvim",
  ft = "markdown",
  opts = {},
}
```

## 配置项

所有选项均可选，默认零配置即可使用：

```lua
require("rex-md-upload").setup({
  -- Rex 上传临时目录，默认 $XDG_STATE_HOME/rex/uploads
  upload_dir = vim.fs.normalize(
    (vim.env.XDG_STATE_HOME or (vim.env.HOME .. "/.local/state")) .. "/rex/uploads"
  ),
  -- 生效的文件类型
  filetypes = { "markdown" },
  -- 附件保存目录：
  --   nil            -> 当前文档同目录
  --   "assets"       -> 当前文档同级子目录
  --   "/abs/path"    -> 绝对路径
  --   fun(buf_path)  -> 动态计算函数
  dest_dir = nil,
  -- 识别为图片语法 `![alt](path)` 的后缀
  image_exts = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "ico" },
  -- 移动后的文件权限（传 false 跳过 chmod）
  file_mode = tonumber("644", 8),
  -- 自定义链接格式：fun(ctx: { filename, rel_path, abs_path, is_image }): string
  format = nil,
})
```

## License

[MIT](LICENSE)
