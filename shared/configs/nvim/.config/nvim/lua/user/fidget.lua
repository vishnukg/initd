require("fidget").setup({
	notification = {
		window = { winblend = 0, border = "none", max_width = 60, max_height = 12, x_padding = 2, y_padding = 1, avoid = { "NvimTree" } },
		view = { stack_upwards = false, icon_separator = "  ", group_separator = "───" },
	},
	progress = {
		display = {
			done_ttl = 2,
			done_icon = "✓",
			done_style = "DiagnosticOk",
			progress_ttl = 10,
			progress_icon = { pattern = "moon", period = 1 },
			format_message = function(msg) return msg.message or "" end,
			format_annote = function(msg) return msg.title or "" end,
			format_group_name = function(group) return "  " .. tostring(group) .. " " end,
		},
	},
})

-- Show vim.notify through fidget, except one harmless message: Neovim reports a
-- path a language server asked to watch that does not exist (gopls and vendor/).
local notify = require("fidget.notification").notify
vim.notify = function(msg, level, opts)
	if msg == "watch.watch: ENOENT: no such file or directory" then return end
	return notify(msg, level, opts)
end
