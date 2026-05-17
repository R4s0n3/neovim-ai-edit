local M = {}
local uv = vim.uv or vim.loop

local state = {
  job_id = nil,
  url = nil,
  ready = false,
  waiters = {},
  starting = false,
  failed = nil,
  probe_timer = nil,
  timeout_timer = nil,
}

local function clear_timer(name)
  local timer = state[name]
  if timer then
    timer:stop()
    timer:close()
    state[name] = nil
  end
end

local function finish_waiters(url, err)
  local waiters = state.waiters
  state.waiters = {}
  for _, cb in ipairs(waiters) do
    cb(url, err)
  end
end

local function set_ready(url)
  if state.ready then
    return
  end

  clear_timer("probe_timer")
  clear_timer("timeout_timer")
  state.url = url
  state.ready = true
  state.failed = nil
  state.starting = false
  finish_waiters(url)
end

local function set_failed(err)
  if state.ready then
    return
  end

  clear_timer("probe_timer")
  clear_timer("timeout_timer")
  state.failed = err
  state.starting = false
  finish_waiters(nil, err)
end

local function parse_listen_url(line)
  return line and line:match("(https?://[%w%.%-_:%[%]]+)")
end

local function configured_url()
  local config = require("ai-edit").config
  local cmd = config.server_cmd or {}
  local host = "127.0.0.1"
  local port

  for i, arg in ipairs(cmd) do
    if arg == "--hostname" and cmd[i + 1] then
      host = cmd[i + 1]
    elseif arg:match("^%-%-hostname=") then
      host = arg:match("^%-%-hostname=(.+)$")
    elseif arg == "--port" and cmd[i + 1] then
      port = tonumber(cmd[i + 1])
    elseif arg:match("^%-%-port=") then
      port = tonumber(arg:match("^%-%-port=(%d+)$"))
    end
  end

  if not port or port == 0 then
    return nil
  end

  if host == "0.0.0.0" or host == "::" then
    host = "127.0.0.1"
  end

  return ("http://%s:%d"):format(host, port)
end

local function probe_url(url)
  if not url or state.ready then
    return
  end

  local job = vim.fn.jobstart({ "curl", "-fsS", url .. "/session" }, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_exit = function(_, code)
      if code == 0 then
        vim.schedule(function()
          set_ready(url)
        end)
      end
    end,
  })

  if job <= 0 then
    set_failed("failed to run curl while checking opencode server readiness")
  end
end

local function start_probe(url)
  if not url or state.probe_timer then
    return
  end

  state.probe_timer = uv.new_timer()
  state.probe_timer:start(0, 250, vim.schedule_wrap(function()
    probe_url(url)
  end))
end

function M.url()
  return state.url
end

function M.when_ready(cb)
  if state.ready then
    cb(state.url)
    return
  end

  if state.failed then
    cb(nil, state.failed)
    return
  end

  table.insert(state.waiters, cb)
  M.ensure_started()
end

function M.ensure_started()
  local config = require("ai-edit").config

  if config.server_url then
    set_ready(config.server_url)
    return
  end

  local fallback_url = configured_url()
  start_probe(fallback_url)

  if state.job_id or state.starting then
    return
  end

  state.starting = true
  state.failed = nil

  state.job_id = vim.fn.jobstart(config.server_cmd, {
    stdout_buffered = false,
    stderr_buffered = false,
    on_stdout = function(_, data)
      for _, line in ipairs(data) do
        local url = parse_listen_url(line)
        if url then
          vim.schedule(function()
            set_ready(url)
          end)
        end
      end
    end,
    on_stderr = function(_, data)
      for _, line in ipairs(data) do
        local url = parse_listen_url(line)
        if url then
          vim.schedule(function()
            set_ready(url)
          end)
        elseif line ~= "" then
          vim.schedule(function()
            vim.notify("[opencode] " .. line, vim.log.levels.DEBUG)
          end)
        end
      end
    end,
    on_exit = function(_, code)
      state.job_id = nil
      state.starting = false
      if state.ready then
        state.ready = false
        state.url = nil
        vim.schedule(function()
          vim.notify("opencode server exited with code " .. code, vim.log.levels.WARN)
        end)
        return
      end

      if fallback_url then
        vim.schedule(function()
          vim.notify("opencode server exited with code " .. code .. "; checking configured port", vim.log.levels.DEBUG)
        end)
      else
        vim.schedule(function()
          set_failed("opencode server exited before printing a listen URL (code " .. code .. ")")
        end)
      end
    end,
  })

  if state.job_id <= 0 then
    state.job_id = nil
    set_failed("failed to start opencode server")
    return
  end

  local timeout_ms = config.server_ready_timeout_ms or 10000
  state.timeout_timer = uv.new_timer()
  state.timeout_timer:start(timeout_ms, 0, vim.schedule_wrap(function()
    if not state.ready then
      set_failed("timed out waiting for opencode server to become ready")
    end
  end))
end

function M.shutdown()
  clear_timer("probe_timer")
  clear_timer("timeout_timer")

  if state.job_id then
    vim.fn.jobstop(state.job_id)
    state.job_id = nil
  end

  state.url = nil
  state.ready = false
  state.starting = false
  state.failed = nil
end

return M
