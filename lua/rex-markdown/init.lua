local M = {}

M.defaults = {
  -- Rex 终端拖拽上传文件的默认落盘目录
  upload_dir = vim.fs.normalize(
    (vim.env.XDG_STATE_HOME or (vim.env.HOME .. "/.local/state")) .. "/rex/uploads"
  ),
  filetypes = { "markdown" },
  -- nil 表示放到当前文档同目录；也支持相对路径（如 "assets"）、绝对路径或 fun(buf_path): string
  dest_dir = nil,
  image_exts = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "ico" },
  -- Rex 上传文件默认权限 0600，归档后放宽为 0644 避免预览或协作权限问题
  file_mode = tonumber("644", 8),
  -- 可选：fun(ctx: { filename: string, rel_path: string, abs_path: string, is_image: boolean }): string
  format = nil,
}

local config = vim.deepcopy(M.defaults)
local ft_set = {}
local image_ext_set = {}
local upload_root = ""
local wrapped = false

local function rebuild_caches()
  ft_set = {}
  for _, ft in ipairs(config.filetypes or {}) do
    ft_set[ft] = true
  end

  image_ext_set = {}
  for _, ext in ipairs(config.image_exts or {}) do
    image_ext_set[ext:lower()] = true
  end

  upload_root = vim.fs.normalize(config.upload_dir):gsub("/+$", "") .. "/"
end

local function parse_shell_words(text)
  local words, cur = {}, {}
  local quote, i, n = nil, 1, #text
  while i <= n do
    local ch = text:sub(i, i)
    if quote == "'" then
      if ch == "'" then
        quote = nil
      else
        cur[#cur + 1] = ch
      end
    elseif quote == '"' then
      if ch == '"' then
        quote = nil
      elseif ch == "\\" and i < n then
        i = i + 1
        cur[#cur + 1] = text:sub(i, i)
      else
        cur[#cur + 1] = ch
      end
    else
      if ch == "'" or ch == '"' then
        quote = ch
      elseif ch == "\\" and i < n then
        i = i + 1
        cur[#cur + 1] = text:sub(i, i)
      elseif ch:match("%s") then
        if #cur > 0 then
          words[#words + 1] = table.concat(cur)
          cur = {}
        end
      else
        cur[#cur + 1] = ch
      end
    end
    i = i + 1
  end
  if #cur > 0 then words[#words + 1] = table.concat(cur) end
  return words
end

local function unique_dest(dir, filename)
  local dst = dir .. "/" .. filename
  if not vim.uv.fs_stat(dst) then return dst, filename end
  local stem, ext = filename:match("^(.*)(%.[^%.]+)$")
  if not stem or stem == "" then stem, ext = filename, "" end
  local idx = 1
  while true do
    local candidate = string.format("%s-%d%s", stem, idx, ext)
    dst = dir .. "/" .. candidate
    if not vim.uv.fs_stat(dst) then return dst, candidate end
    idx = idx + 1
  end
end

local function move_file(src, dst)
  if vim.uv.fs_rename(src, dst) then return true end
  local ok, err = vim.uv.fs_copyfile(src, dst)
  if not ok then return false, err end
  vim.uv.fs_unlink(src)
  return true
end

local function resolve_target_dir(buf_path)
  local buf_dir = vim.fs.dirname(buf_path)
  local opt = config.dest_dir
  if not opt or opt == "" then return buf_dir, "." end

  local resolved = type(opt) == "function" and opt(buf_path) or opt
  if not resolved or resolved == "" or resolved == "." then return buf_dir, "." end

  local abs_dir = vim.startswith(resolved, "/") and vim.fs.normalize(resolved)
    or vim.fs.normalize(buf_dir .. "/" .. resolved)
  local rel_prefix = vim.fs.relpath(buf_dir, abs_dir)
  if not rel_prefix or rel_prefix == "" then
    rel_prefix = "."
  elseif not vim.startswith(rel_prefix, ".") then
    rel_prefix = "./" .. rel_prefix
  end
  return abs_dir, rel_prefix
end

local function default_format(ctx)
  local link = ctx.rel_path
  if link:match("[%s%(%)]") then link = "<" .. link .. ">" end
  if ctx.is_image then
    local alt = ctx.filename:gsub("%.[^%.]+$", "")
    return string.format("![%s](%s)", alt, link)
  end
  return string.format("[%s](%s)", ctx.filename, link)
end

function M.handle_paste(lines)
  local words = parse_shell_words(table.concat(lines, "\n"))
  if #words == 0 then return nil end

  -- 仅当全部 token 均为 Rex 上传目录下的真实文件时才拦截，避免误伤普通粘贴
  local files = {}
  for _, w in ipairs(words) do
    local norm = vim.fs.normalize(w)
    if not vim.startswith(norm, upload_root) then return nil end
    local st = vim.uv.fs_stat(norm)
    if not st or st.type ~= "file" then return nil end
    files[#files + 1] = norm
  end

  local buf_path = vim.api.nvim_buf_get_name(0)
  if buf_path == "" then
    vim.notify("请先保存当前文档，再拖入附件", vim.log.levels.WARN)
    return nil
  end

  local target_dir, rel_prefix = resolve_target_dir(buf_path)
  if vim.fn.isdirectory(target_dir) == 0 then vim.fn.mkdir(target_dir, "p") end

  local out = {}
  local formatter = config.format or default_format
  for _, src in ipairs(files) do
    local dst, final_name = unique_dest(target_dir, vim.fs.basename(src))
    local ok, err = move_file(src, dst)
    if not ok then
      vim.notify("移动附件失败: " .. tostring(err), vim.log.levels.ERROR)
      return nil
    end
    if config.file_mode then vim.uv.fs_chmod(dst, config.file_mode) end

    local ext = (final_name:match("%.([^%.]+)$") or ""):lower()
    local rel_path = (rel_prefix == "." and "./" or (rel_prefix .. "/")) .. final_name
    out[#out + 1] = formatter {
      filename = final_name,
      rel_path = rel_path,
      abs_path = dst,
      is_image = image_ext_set[ext] == true,
    }
  end
  return out
end

local function install_paste_hook()
  if wrapped then return end
  wrapped = true

  local orig_paste = vim.paste
  local stream_buf = nil

  ---@diagnostic disable-next-line: duplicate-set-field
  vim.paste = function(lines, phase)
    if not ft_set[vim.bo.filetype] then return orig_paste(lines, phase) end

    if phase == 1 then
      stream_buf = vim.deepcopy(lines)
      return true
    elseif phase == 2 then
      if stream_buf and #lines > 0 then
        stream_buf[#stream_buf] = (stream_buf[#stream_buf] or "") .. lines[1]
        for i = 2, #lines do
          stream_buf[#stream_buf + 1] = lines[i]
        end
      end
      return true
    elseif phase == 3 then
      local buf = stream_buf or {}
      stream_buf = nil
      if #lines > 0 then
        buf[#buf] = (buf[#buf] or "") .. lines[1]
        for i = 2, #lines do
          buf[#buf + 1] = lines[i]
        end
      end
      local replaced = M.handle_paste(buf)
      return orig_paste(replaced or buf, -1)
    end

    local replaced = M.handle_paste(lines)
    return orig_paste(replaced or lines, phase)
  end
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  rebuild_caches()
  install_paste_hook()
end

return M
