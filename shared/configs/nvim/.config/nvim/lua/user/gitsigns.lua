require("gitsigns").setup({
	signs = {
		add = { text = "┃" },
		change = { text = "┃" },
		delete = { text = "󰆴" },
		topdelete = { text = "‾" },
		changedelete = { text = "~" },
		untracked = { text = "┆" },
	},
	signcolumn = true, -- Toggle with `:Gitsigns toggle_signs`
	numhl = false, -- Toggle with `:Gitsigns toggle_numhl`
	linehl = false, -- Toggle with `:Gitsigns toggle_linehl`
	word_diff = false, -- Toggle with `:Gitsigns toggle_word_diff`
	watch_gitdir = {
		follow_files = true,
	},
	auto_attach = true,
	attach_to_untracked = false,
	current_line_blame = false, -- Toggle with `:Gitsigns toggle_current_line_blame`
	current_line_blame_opts = {
		virt_text = true,
		virt_text_pos = "eol", -- 'eol' | 'overlay' | 'right_align'
		delay = 1000,
		ignore_whitespace = false,
		virt_text_priority = 100,
	},
	current_line_blame_formatter = "<author>, <author_time:%R> - <summary>",
	max_file_length = 40000,
	-- No border: the float inherits vim.o.winborder ("rounded", options.lua).
	preview_config = {
		style = "minimal",
		relative = "cursor",
		row = 0,
		col = 1,
	},
	-- Hunk review: the quick way to read, keep or throw away what an agent
	-- (or anyone else) changed in a file since the last commit.
	on_attach = function(bufnr)
		local gs = require("gitsigns")
		local function map(mode, lhs, rhs, desc)
			vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
		end

		-- ]c / [c keep their built-in meaning in a diff window.
		map("n", "]c", function()
			if vim.wo.diff then vim.cmd.normal({ "]c", bang = true }) else gs.nav_hunk("next") end
		end, "Git: next hunk")
		map("n", "[c", function()
			if vim.wo.diff then vim.cmd.normal({ "[c", bang = true }) else gs.nav_hunk("prev") end
		end, "Git: previous hunk")

		map("n", "<leader>hp", gs.preview_hunk, "Git: preview hunk")
		map("n", "<leader>hr", gs.reset_hunk, "Git: reset hunk")
		map("v", "<leader>hr", function() gs.reset_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Git: reset selected lines")
		map("n", "<leader>hs", gs.stage_hunk, "Git: stage hunk (again to unstage)")
		map("v", "<leader>hs", function() gs.stage_hunk({ vim.fn.line("."), vim.fn.line("v") }) end, "Git: stage selected lines")
		map("n", "<leader>hd", gs.diffthis, "Git: diff file against the index")
		map("n", "<leader>hb", function() gs.blame_line({ full = true }) end, "Git: blame line")
	end,
})
