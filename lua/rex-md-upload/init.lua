local M = {}

local function default_upload_dir()
  local state_home = vim.env.XDG_STATE_HOME
  if not state_home or state_home == "" then
    state_home = (vim.env.HOME or "") .. "/.local/state"
  end
  return vim.fs.normalize(state_home .. "/rex/uploads")
end

M.defaults = {
  -- Rex 终端拖拽上传文件的默认落盘目录
  upload_dir = default_upload_dir(),
  filetypes = { "markdown" },
  -- nil 表示放到当前文档同目录；也支持相对路径（如 "assets"、"../assets"）、绝对路径或 fun(buf_path): string
  dest_dir = nil,
  image_exts = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "ico" },
  -- Rex 上传文件默认权限 0600，归档后放宽为 0644 避免预览或协作权限问题（设为 false 跳过 chmod）
  file_mode = tonumber("644", 8),
  -- 可选：fun(ctx: { filename: string, rel_path: string, abs_path: string, is_image: boolean }): string
  format = nil,
}

local config = vim.deepcopy(M.defaults)
local ft_set = {}
local image_ext_set = {}
local upload_root = ""
local upload_root_tilde = nil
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
  upload_root_tilde = nil
  local home = vim.env.HOME
  if home and home ~= "" then
    local norm_home = vim.fs.normalize(home):gsub("/+$", "") .. "/"
    if vim.startswith(upload_root, norm_home) then
      upload_root_tilde = "~/" .. upload_root:sub(#norm_home + 1)
    end
  end
end

rebuild_caches()

--- O(1) pre-filter to reject ordinary text pastes without concatenating or tokenizing.
--- Returns: false (definitely not a Rex upload), true (plausible), nil (only whitespace so far).
local function may_start_with_upload(lines, is_partial)
  for i = 1, #lines do
    local s = lines[i]
    local idx = s:find("%S")
    if idx then
      local b = s:byte(idx)
      -- Must begin with '/', '~', "'", '"', or '\'
      if b ~= 47 and b ~= 126 and b ~= 39 and b ~= 34 and b ~= 92 then return false end
      if b == 92 then return true end

      local start_idx = (b == 39 or b == 34) and (idx + 1) or idx
      if start_idx > #s then return is_partial and true or false end

      local rem = s:sub(start_idx)
      local seg = rem:match("^[^\\'\"%s]+") or ""
      if seg == "" or seg:find("..", 1, true) then return true end
      if vim.startswith(seg, upload_root) or vim.startswith(upload_root, seg) then return true end
      if
        upload_root_tilde
        and (vim.startswith(seg, upload_root_tilde) or vim.startswith(upload_root_tilde, seg))
      then
        return true
      end
      return false
    end
  end
  return nil
end

local function for_each_shell_word(text, cb)
  local cur = {}
  local quote, i, n = nil, 1, #text
  while i <= n do
    if quote == "'" then
      local j = text:find("'", i, true)
      if not j then
        cur[#cur + 1] = text:sub(i)
        break
      end
      if j > i then cur[#cur + 1] = text:sub(i, j - 1) end
      quote = nil
      i = j + 1
    elseif quote == '"' then
      local j = text:find('["\\]', i)
      if not j then
        cur[#cur + 1] = text:sub(i)
        break
      end
      if j > i then cur[#cur + 1] = text:sub(i, j - 1) end
      if text:byte(j) == 34 then -- '"'
        quote = nil
        i = j + 1
      elseif j < n then
        cur[#cur + 1] = text:sub(j + 1, j + 1)
        i = j + 2
      else
        cur[#cur + 1] = "\\"
        i = j + 1
      end
    else
      local j = text:find("['\"\\\\%s]", i)
      if not j then
        cur[#cur + 1] = text:sub(i)
        break
      end
      if j > i then cur[#cur + 1] = text:sub(i, j - 1) end
      local b = text:byte(j)
      if b == 39 then -- "'"
        quote = "'"
        i = j + 1
      elseif b == 34 then -- '"'
        quote = '"'
        i = j + 1
      elseif b == 92 then -- '\\'
        if j < n then
          cur[#cur + 1] = text:sub(j + 1, j + 1)
          i = j + 2
        else
          cur[#cur + 1] = "\\"
          i = j + 1
        end
      else -- whitespace
        if #cur > 0 then
          if cb(table.concat(cur)) == false then return false end
          cur = {}
        end
        local next_non_ws = text:find("%S", j + 1)
        if not next_non_ws then break end
        i = next_non_ws
      end
    end
  end
  if #cur > 0 then
    if cb(table.concat(cur)) == false then return false end
  end
  return true
end

local function unique_dest(dir, filename)
  local dst = dir .. "/" .. filename
  if not vim.uv.fs_lstat(dst) then return dst, filename end
  local stem, ext = filename:match("^(.*)(%.[^%.]+)$")
  if not stem or stem == "" then stem, ext = filename, "" end
  local idx = 1
  while true do
    local candidate = string.format("%s-%d%s", stem, idx, ext)
    dst = dir .. "/" .. candidate
    if not vim.uv.fs_lstat(dst) then return dst, candidate end
    idx = idx + 1
  end
end

local function move_file(src, dst)
  if vim.uv.fs_rename(src, dst) then return true end
  local ok, err = vim.uv.fs_copyfile(src, dst, { excl = true, ficlone = true })
  if not ok then return false, err end
  vim.uv.fs_unlink(src)
  return true
end

local function split_path(p)
  local parts = {}
  for seg in p:gmatch("[^/]+") do
    parts[#parts + 1] = seg
  end
  return parts
end

local function relative_path(base, target)
  local norm_base = vim.fs.normalize(base):gsub("/+$", "")
  local norm_target = vim.fs.normalize(target):gsub("/+$", "")
  if norm_base == norm_target then return "." end

  local base_parts = split_path(norm_base)
  local target_parts = split_path(norm_target)
  local common = 0
  local limit = math.min(#base_parts, #target_parts)
  for i = 1, limit do
    if base_parts[i] == target_parts[i] then
      common = i
    else
      break
    end
  end

  local rel = {}
  for _ = common + 1, #base_parts do
    rel[#rel + 1] = ".."
  end
  for i = common + 1, #target_parts do
    rel[#rel + 1] = target_parts[i]
  end
  if #rel == 0 then return "." end
  local prefix = table.concat(rel, "/")
  if not vim.startswith(prefix, "../") and prefix ~= ".." then
    prefix = "./" .. prefix
  end
  return prefix
end

local function resolve_target_dir(buf_path)
  local buf_dir = vim.fs.normalize(vim.fs.dirname(buf_path))
  local opt = config.dest_dir
  if not opt or opt == "" then return buf_dir, "." end

  local resolved = type(opt) == "function" and opt(buf_path) or opt
  if not resolved or resolved == "" or resolved == "." then return buf_dir, "." end

  local is_abs = vim.startswith(resolved, "/") or vim.startswith(resolved, "~")
  local abs_dir = is_abs and vim.fs.normalize(resolved)
    or vim.fs.normalize(buf_dir .. "/" .. resolved)
  return abs_dir, relative_path(buf_dir, abs_dir)
end

local function escape_md_label(text)
  return (text:gsub("([%[%]])", "\\%1"))
end

local function default_format(ctx)
  local link = ctx.rel_path
  if link:match("[%s%(%)<>]") then
    link = "<" .. link:gsub("[<>]", function(c) return c == "<" and "%3C" or "%3E" end) .. ">"
  end
  if ctx.is_image then
    local stem = ctx.filename:match("^(.*)%.[^%.]+$")
    local alt = (stem and stem ~= "") and stem or ctx.filename
    return string.format("![%s](%s)", escape_md_label(alt), link)
  end
  return string.format("[%s](%s)", escape_md_label(ctx.filename), link)
end

function M.handle_paste(lines)
  if not lines or #lines == 0 then return nil end
  if may_start_with_upload(lines, false) ~= true then return nil end

  -- 仅当全部 token 均为 Rex 上传目录下的真实文件时才拦截，避免误伤普通粘贴
  local files, seen = {}, {}
  local text = #lines == 1 and lines[1] or table.concat(lines, "\n")
  local valid = for_each_shell_word(text, function(w)
    local norm = vim.fs.normalize(w)
    if not vim.startswith(norm, upload_root) then return false end
    local st = vim.uv.fs_stat(norm)
    if not st or st.type ~= "file" then return false end
    if not seen[norm] then
      seen[norm] = true
      files[#files + 1] = norm
    end
  end)
  if not valid or #files == 0 then return nil end

  local buf_path = vim.api.nvim_buf_get_name(0)
  if buf_path == "" then
    vim.notify("请先保存当前文档，再拖入附件", vim.log.levels.WARN)
    return nil
  end

  local target_dir, rel_prefix = resolve_target_dir(buf_path)
  local dir_stat = vim.uv.fs_stat(target_dir)
  if not dir_stat then
    local ok, err = pcall(vim.fn.mkdir, target_dir, "p")
    if not ok then
      vim.notify("创建附件目录失败: " .. tostring(err), vim.log.levels.ERROR)
      return nil
    end
  elseif dir_stat.type ~= "directory" then
    vim.notify("附件目标路径不是目录: " .. target_dir, vim.log.levels.ERROR)
    return nil
  end

  local out = {}
  local moved_count = 0
  local formatter = config.format or default_format
  for _, src in ipairs(files) do
    local dst, final_name = unique_dest(target_dir, vim.fs.basename(src))
    local ok, err = move_file(src, dst)
    if not ok then
      vim.notify("移动附件失败: " .. tostring(err), vim.log.levels.ERROR)
      out[#out + 1] = src
    else
      moved_count = moved_count + 1
      if type(config.file_mode) == "number" then vim.uv.fs_chmod(dst, config.file_mode) end

      local ext = (final_name:match("%.([^%.]+)$") or ""):lower()
      local rel_path = (rel_prefix == "." and "./" or (rel_prefix .. "/")) .. final_name
      out[#out + 1] = formatter {
        filename = final_name,
        rel_path = rel_path,
        abs_path = dst,
        is_image = image_ext_set[ext] == true,
      }
    end
  end
  if moved_count == 0 then return nil end
  return out
end

local function append_lines(buf, lines)
  if #lines == 0 then return end
  if #buf == 0 then
    for i = 1, #lines do
      buf[i] = lines[i]
    end
  else
    buf[#buf] = buf[#buf] .. lines[1]
    for i = 2, #lines do
      buf[#buf + 1] = lines[i]
    end
  end
end

local function should_intercept()
  if not ft_set[vim.bo.filetype] then return false end
  if vim.bo.buftype ~= "" or not vim.bo.modifiable then return false end
  local mode = vim.api.nvim_get_mode().mode
  if vim.startswith(mode, "c") or vim.startswith(mode, "t") then return false end
  return true
end

local function install_paste_hook()
  if wrapped then return end
  wrapped = true

  local orig_paste = vim.paste
  local stream_buf = nil
  local stream_passthrough = false

  ---@diagnostic disable-next-line: duplicate-set-field
  vim.paste = function(lines, phase)
    if not should_intercept() then
      if phase == 3 or phase == -1 then
        stream_buf = nil
        stream_passthrough = false
      end
      return orig_paste(lines, phase)
    end

    if phase == 1 then
      stream_buf = nil
      stream_passthrough = false
      if may_start_with_upload(lines, true) == false then
        stream_passthrough = true
        return orig_paste(lines, phase)
      end
      stream_buf = {}
      append_lines(stream_buf, lines)
      return true
    elseif phase == 2 then
      if stream_passthrough then return orig_paste(lines, phase) end
      if not stream_buf then stream_buf = {} end
      append_lines(stream_buf, lines)
      if may_start_with_upload(stream_buf, true) == false then
        local flush = stream_buf
        stream_buf = nil
        stream_passthrough = true
        return orig_paste(flush, 1)
      end
      return true
    elseif phase == 3 then
      if stream_passthrough then
        stream_passthrough = false
        return orig_paste(lines, phase)
      end
      local buf = stream_buf or {}
      stream_buf = nil
      append_lines(buf, lines)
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
