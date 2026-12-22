local function on_attach(buf)
	local api = require("nvim-tree.api")
	api.config.mappings.default_on_attach(buf)
	vim.keymap.set("n", "u", api.tree.change_root_to_parent, { buffer = buf, silent = true, nowait = true, desc = "nvim-tree: Up" })
end

require("nvim-tree").setup({
	on_attach = on_attach,
	disable_netrw = true,
	sync_root_with_cwd = true,
	view = { width = { min = 30 } },
	update_focused_file = { enable = true },
	git = { timeout = 500 },
	renderer = {
		root_folder_label = ":t",
		icons = {
			glyphs = {
				git = {
					unstaged = "",
					staged = "S",
					untracked = "U",
					ignored = "*",
				},
			},
		},
	},
	filters = { git_ignored = false },
	actions = {
		open_file = { quit_on_open = true, window_picker = { enable = false } },
	},
})

-- When the tree is the last window: show a file that is still open, else quit.
vim.api.nvim_create_autocmd("BufEnter", {
	group = vim.api.nvim_create_augroup("NvimTreeAutoClose", { clear = true }),
	nested = true,
	callback = function()
		if #vim.api.nvim_list_wins() > 1 or not require("nvim-tree.api").tree.is_tree_buf() then return end
		local open = vim.fn.getbufinfo({ buflisted = 1 })[1]
		vim.schedule(function() vim.cmd(open and "vsplit | buffer " .. open.bufnr or "quit") end)
	end,
})
