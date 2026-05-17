local api = require("ai-edit.api")
local M = {}

local function clamp(value, min_value, max_value)
  return math.max(min_value, math.min(value, max_value))
end

local function get_visual_selection()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.visualmode()

  vim.cmd([[normal! <Esc>]])

  local start_pos = vim.fn.getpos("'<")
  local end_pos = vim.fn.getpos("'>")
  local s_row, s_col = start_pos[2], start_pos[3]
  local e_row, e_col = end_pos[2], end_pos[3]

  if s_row > e_row or (s_row == e_row and s_col > e_col) then
    s_row, e_row = e_row, s_row
    s_col, e_col = e_col, s_col
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, s_row - 1, e_row, false)
  if #lines == 0 then
    return nil
  end

  if mode == "V" then
    return {
      bufnr = bufnr,
      mode = mode,
      text = table.concat(lines, "\n"),
      s_row = s_row,
      e_row = e_row,
      filetype = vim.bo[bufnr].filetype,
    }
  end

  s_col = clamp(s_col, 1, #lines[1] + 1)
  e_col = clamp(e_col, 0, #lines[#lines])

  if #lines == 1 then
    lines[1] = string.sub(lines[1], s_col, e_col)
  else
    lines[1] = string.sub(lines[1], s_col)
    lines[#lines] = string.sub(lines[#lines], 1, e_col)
  end

  return {
    bufnr = bufnr,
    mode = mode,
    text = table.concat(lines, "\n"),
    s_row = s_row,
    s_col = s_col,
    e_row = e_row,
    e_col = e_col,
    filetype = vim.bo[bufnr].filetype,
  }
end

local function split_replacement(text)
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  return lines
end

local function replace_selection(sel, new_text)
  if not vim.api.nvim_buf_is_valid(sel.bufnr) then
    vim.notify("AI Edit error: source buffer was closed", vim.log.levels.ERROR)
    return
  end

  local new_lines = split_replacement(new_text)
  if sel.mode == "V" then
    vim.api.nvim_buf_set_lines(sel.bufnr, sel.s_row - 1, sel.e_row, false, new_lines)
    return
  end

  vim.api.nvim_buf_set_text(sel.bufnr, sel.s_row - 1, sel.s_col - 1, sel.e_row - 1, sel.e_col, new_lines)
end

function M.open_prompt()
  local sel = get_visual_selection()
  if not sel then
    vim.notify("No selection found", vim.log.levels.WARN)
    return
  end

  local width = math.min(80, math.floor(vim.o.columns * 0.6))
  local height = 5

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    width = width,
    height = height,
    row = 1,
    col = 0,
    style = "minimal",
    border = "rounded",
    title = " AI Edit - describe the change ",
    title_pos = "center",
    footer = " <CR> submit  |  <Esc> cancel ",
    footer_pos = "center",
  })

  vim.wo[win].wrap = true
  vim.cmd("startinsert")

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local function submit()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local prompt = table.concat(lines, "\n")
    close()

    if prompt:match("^%s*$") then
      vim.notify("Empty prompt, aborting", vim.log.levels.WARN)
      return
    end

    vim.notify("AI Edit: opencode thinking...", vim.log.levels.INFO)

    api.request(prompt, sel.text, sel.filetype, function(err, result)
      vim.schedule(function()
        if err then
          vim.notify("AI Edit error: " .. err, vim.log.levels.ERROR)
          return
        end
        local ok, replace_err = pcall(replace_selection, sel, result)
        if not ok then
          vim.notify("AI Edit replacement failed: " .. replace_err, vim.log.levels.ERROR)
          return
        end
        vim.notify("AI Edit: done", vim.log.levels.INFO)
      end)
    end)
  end

  local opts = { buffer = buf, nowait = true, silent = true }
  vim.keymap.set({ "n", "i" }, "<CR>", submit, opts)
  vim.keymap.set("n", "<Esc>", close, opts)
  vim.keymap.set("n", "q", close, opts)
end

return M
