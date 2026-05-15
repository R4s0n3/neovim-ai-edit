local M = {}

M.config = {
	-- If nil, plugin will spawn its own `opencode serve` instance
	server_url = nil,
	-- Command to launch opencode server (used when server_url is nil)
	server_cmd = { "opencode", "serve", "--port", "0", "--hostname", "127.0.0.1" },
	-- Model identifier opencode should use (provider/model)
	model = "opencode/minimax-m2.5-free",
	keymap = "<M-i>",
	-- Reuse one session for the Neovim instance
	reuse_session = true,
}

function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", M.config, opts or {})

	require("ai-edit.server").ensure_started()

	vim.keymap.set("v", M.config.keymap, function()
		require("ai-edit.ui").open_prompt()
	end, { desc = "AI Edit: prompt for selection" })

	vim.api.nvim_create_autocmd("VimLeavePre", {
		callback = function()
			require("ai-edit.server").shutdown()
		end,
	})
end

return M
