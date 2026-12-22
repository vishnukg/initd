local gs = require("gitsigns")

gs.setup({
	signs = {
		delete = { text = "󰆴" },
		topdelete = { text = "‾" },
	},
	-- Reviewing hunks: read, keep or throw away what an agent (or anyone else)
	-- changed in a file since the last commit.
	on_attach = function(buf)
		local function map(mode, lhs, rhs, desc)
			vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, desc = "Git: " .. desc })
		end
		-- ]c and [c keep their built-in meaning in a diff window.
		local function hunk(key, direction)
			return function()
				if vim.wo.diff then vim.cmd.normal({ key, bang = true }) else gs.nav_hunk(direction) end
			end
		end
		local function selected(action)
			return function() action({ vim.fn.line("."), vim.fn.line("v") }) end
		end

		map("n", "]c", hunk("]c", "next"), "next hunk")
		map("n", "[c", hunk("[c", "prev"), "previous hunk")
		map("n", "<leader>hp", gs.preview_hunk, "preview hunk")
		map("n", "<leader>hr", gs.reset_hunk, "reset hunk")
		map("v", "<leader>hr", selected(gs.reset_hunk), "reset selected lines")
		map("n", "<leader>hs", gs.stage_hunk, "stage hunk (again to unstage)")
		map("v", "<leader>hs", selected(gs.stage_hunk), "stage selected lines")
		map("n", "<leader>hd", gs.diffthis, "diff file against the index")
		map("n", "<leader>hb", function() gs.blame_line({ full = true }) end, "blame line")
	end,
})
