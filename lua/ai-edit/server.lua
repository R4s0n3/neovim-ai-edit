local M = {}

local state = {
	job_id = nil,
	url = nil,
	ready = false,
	waiters = {},
}

local function set_ready(url)
	state.url = url
	state.ready = true
	for _, cb in ipairs(state.waiters) do
		cb(url)
	end
	state.waiters = {}
end

function M.url()
	return state.url
end

-- Call cb(url) once the server is ready
function M.when_ready(cb)
	if state.ready then
		cb(state.url)
	else
		table.insert(state.waiters, cb)
	end
end

function M.ensure_started()
	local config = require("ai-edit").config

	if config.server_url then
		set_ready(config.server_url)
		return
	end

	if state.job_id then
		return
	end

	state.job_id = vim.fn.jobstart(config.server_cmd, {
		on_stdout = function(_, data)
			for _, line in ipairs(data) do
				-- opencode prints something like: "opencode server listening on http://127.0.0.1:PORT"
				local url = line:match("(https?://[%w%.:]+)")
				if url and not state.ready then
					set_ready(url)
				end
			end
		end,
		on_stderr = function(_, data)
			for _, line in ipairs(data) do
				if line ~= "" then
					vim.schedule(function()
						vim.notify("[opencode] " .. line, vim.log.levels.DEBUG)
					end)
				end
			end
		end,
		on_exit = function(_, code)
			state.job_id = nil
			state.ready = false
			state.url = nil
			vim.schedule(function()
				vim.notify("opencode server exited with code " .. code, vim.log.levels.WARN)
			end)
		end,
	})

	if state.job_id <= 0 then
		vim.notify("Failed to start opencode server", vim.log.levels.ERROR)
	end
end

function M.shutdown()
	if state.job_id then
		vim.fn.jobstop(state.job_id)
		state.job_id = nil
	end
end

return M
