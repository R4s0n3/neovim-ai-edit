local server = require("ai-edit.server")
local M = {}

local cached_session_id = nil

local SYSTEM_PROMPT = [[
You are a code editing assistant inside Neovim. The user will provide a code
snippet and an instruction. Respond with ONLY the replacement code - no
markdown fences, no commentary, no explanations. Preserve indentation style.
Output exactly what should replace the selection.
]]

local function strip_fences(text)
  text = text:gsub("^```[%w]*\n", "")
  text = text:gsub("\n```%s*$", "")
  return text
end

local function curl(method, url, body, callback)
  local args = { "curl", "-sS", "-X", method, url }
  if body then
    table.insert(args, "-H")
    table.insert(args, "content-type: application/json")
    table.insert(args, "-d")
    table.insert(args, vim.json.encode(body))
  end

  local stdout, stderr = {}, {}
  local job = vim.fn.jobstart(args, {
    on_stdout = function(_, data)
      for _, l in ipairs(data) do
        if l ~= "" then
          table.insert(stdout, l)
        end
      end
    end,
    on_stderr = function(_, data)
      for _, l in ipairs(data) do
        if l ~= "" then
          table.insert(stderr, l)
        end
      end
    end,
    on_exit = function(_, code)
      if code ~= 0 then
        callback("curl " .. code .. ": " .. table.concat(stderr, "\n"))
        return
      end
      local raw = table.concat(stdout, "\n")
      if raw == "" then
        callback(nil, nil)
        return
      end
      local ok, decoded = pcall(vim.json.decode, raw)
      if not ok then
        callback("decode error: " .. raw)
        return
      end
      callback(nil, decoded)
    end,
  })

  if job <= 0 then
    callback("failed to run curl")
  end
end

local function create_session(base, callback)
  curl("POST", base .. "/session", vim.empty_dict(), function(err, data)
    if err then
      return callback(err)
    end
    if not data or not data.id then
      return callback("no session id in response: " .. vim.inspect(data))
    end
    callback(nil, data.id)
  end)
end

local function ensure_session(base, callback)
  local config = require("ai-edit").config
  if config.reuse_session and cached_session_id then
    return callback(nil, cached_session_id)
  end
  create_session(base, function(err, id)
    if err then
      return callback(err)
    end
    cached_session_id = id
    callback(nil, id)
  end)
end

local function extract_text(msg)
  if not msg then
    return nil
  end

  local parts = msg.parts or (msg.info and msg.info.parts)
  if parts then
    local chunks = {}
    for _, p in ipairs(parts) do
      if p.type == "text" and p.text then
        table.insert(chunks, p.text)
      end
    end
    if #chunks > 0 then
      return table.concat(chunks, "\n")
    end
  end

  if type(msg.text) == "string" then
    return msg.text
  end
  return nil
end

function M.request(prompt, snippet, filetype, callback)
  server.when_ready(function(base, ready_err)
    if ready_err then
      return callback(ready_err)
    end
    if not base then
      return callback("opencode server is not ready")
    end

    ensure_session(base, function(err, session_id)
      if err then
        return callback(err)
      end

      local config = require("ai-edit").config
      local provider, model = config.model:match("^([^/]+)/(.+)$")
      if not provider then
        return callback("model must be 'provider/model', got: " .. config.model)
      end

      local user_text = string.format(
        "Filetype: %s\n\nSelected code:\n```\n%s\n```\n\nInstruction: %s",
        filetype,
        snippet,
        prompt
      )

      local body = {
        providerID = provider,
        modelID = model,
        system = SYSTEM_PROMPT,
        parts = {
          { type = "text", text = user_text },
        },
      }

      local url = base .. "/session/" .. session_id .. "/message"
      curl("POST", url, body, function(perr, data)
        if perr then
          return callback(perr)
        end
        local text = extract_text(data)
        if not text then
          return callback("no text in response: " .. vim.inspect(data))
        end
        callback(nil, strip_fences(text))
      end)
    end)
  end)
end

return M
