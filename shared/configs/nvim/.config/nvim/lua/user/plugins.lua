-- Every plugin, and what makes it load. Settings longer than a few lines live
-- in user/<name>.lua. "VeryLazy" is just after the first paint: those plugins
-- also pick up the file that is already open. The reasons behind the load
-- order are in docs/nvim.md.
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
	local result = vim.fn.system({
		"git", "clone", "--filter=blob:none", "--branch=stable",
		"https://github.com/folke/lazy.nvim.git", lazypath,
	})
	if vim.v.shell_error ~= 0 then error("Failed to install lazy.nvim:\n" .. result) end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
	-- ── Look ──────────────────────────────────────────────────────────────────
	{
		"Mofiqul/vscode.nvim",
		lazy = false,
		priority = 1000, -- before everything else, so its colours are there
		config = function() require("user.colorscheme") end,
	},
	{
		"nvim-lualine/lualine.nvim",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		event = "VeryLazy",
		config = function() require("user.lualine") end,
	},
	{
		"lukas-reineke/indent-blankline.nvim",
		config = function(_, opts)
			local hooks = require("ibl.hooks")
			hooks.register(hooks.type.ACTIVE, function(buf) return not vim.b[buf].large_file end)
			require("ibl").setup(opts)
		end,
		event = "VeryLazy",
		opts = { indent = { char = "╎" } },
	},

	-- ── Files and search ──────────────────────────────────────────────────────
	{
		"nvim-tree/nvim-tree.lua",
		version = "*",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		cmd = { "NvimTreeToggle", "NvimTreeFocus", "NvimTreeOpen" },
		init = function()
			-- `nvim some/dir` must load the tree too, since netrw is off.
			vim.api.nvim_create_autocmd("BufEnter", {
				group = vim.api.nvim_create_augroup("NvimTreeDirectoryLoad", { clear = true }),
				nested = true,
				callback = function(args)
					if args.file == "" or vim.fn.isdirectory(args.file) ~= 1 then return end
					vim.api.nvim_del_autocmd(args.id)
					require("nvim-tree.api").tree.open({ path = args.file })
				end,
			})
		end,
		config = function() require("user.nvimtree") end,
	},
	{
		"ibhagwan/fzf-lua",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		cmd = "FzfLua",
		config = function() require("user.fzf") end,
	},
	{ "MagicDuck/grug-far.nvim", cmd = "GrugFar", opts = {} },

	-- ── Editing ───────────────────────────────────────────────────────────────
	{
		"nvim-treesitter/nvim-treesitter",
		lazy = false, -- does not support lazy loading
		build = ":TSUpdate",
		config = function() require("user.treesitter") end,
	},
	{
		"windwp/nvim-autopairs",
		event = "InsertEnter",
		config = function() require("user.autopairs") end,
	},
	{ "kylechui/nvim-surround", version = "*", event = "VeryLazy", opts = {} },
	{
		"saghen/blink.cmp",
		version = "1.*",
		event = "VeryLazy",
		dependencies = { "rafamadriz/friendly-snippets" },
		config = function() require("user.cmp") end,
	},

	-- ── Git ───────────────────────────────────────────────────────────────────
	{
		"lewis6991/gitsigns.nvim",
		event = "VeryLazy",
		config = function() require("user.gitsigns") end,
	},

	-- ── Language servers, linting, formatting (the tools come from mise) ──────
	{
		"neovim/nvim-lspconfig",
		event = "VeryLazy",
		dependencies = {
			"saghen/blink.cmp", -- tells the servers what completion supports
			{ "j-hui/fidget.nvim", config = function() require("user.fidget") end },
		},
		config = function() require("user.lsp") end,
	},
	{
		"mfussenegger/nvim-lint",
		event = "VeryLazy",
		config = function() require("user.lint") end,
	},
	{
		"stevearc/conform.nvim",
		event = "BufWritePre",
		cmd = "ConformInfo",
		config = function() require("user.conform") end,
	},
	{
		"folke/trouble.nvim",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		cmd = "Trouble",
		opts = {},
	},

	-- ── Tests and coverage ────────────────────────────────────────────────────
	{
		"nvim-neotest/neotest",
		lazy = true,
		dependencies = {
			"nvim-lua/plenary.nvim",
			"nvim-neotest/nvim-nio",
			"nvim-treesitter/nvim-treesitter",
			"nvim-neotest/neotest-jest",
			"marilari88/neotest-vitest",
			"fredrikaverpil/neotest-golang",
			"nsidorenco/neotest-vstest",
			"nvim-neotest/neotest-python",
		},
		config = function() require("user.neotest") end,
	},
	{
		"andythigpen/nvim-coverage",
		dependencies = { "nvim-lua/plenary.nvim" },
		cmd = {
			"Coverage", "CoverageLoad", "CoverageLoadLcov", "CoverageShow",
			"CoverageHide", "CoverageToggle", "CoverageClear", "CoverageSummary",
		},
		config = function() require("user.coverage") end,
	},

	-- ── File types ────────────────────────────────────────────────────────────
	{
		"MeanderingProgrammer/render-markdown.nvim",
		dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-tree/nvim-web-devicons" },
		event = { "BufReadPre *.md", "BufNewFile *.md" }, -- not `ft`, which opens Markdown 16 ms slower
		opts = {
			max_file_size = 0.5, -- MiB, same cutoff as LargeFile
			latex = { enabled = false }, -- nothing here can render it
			completions = { lsp = { enabled = true } },
			sign = { enabled = false },
			heading = { icons = {}, backgrounds = {} },
			code = { disable_background = true, highlight_border = false, border = "none", language_icon = false }, -- no grey panel
			pipe_table = { style = "normal" },
		},
	},
}, {
	change_detection = { enabled = false }, -- restart nvim after editing plugins.lua; skips startup file watchers
	performance = {
		rtp = {
			disabled_plugins = {
				"dir", "gzip", "net", "netrwPlugin", "rplugin", "spellfile",
				"tarPlugin", "tutor", "zip",
			},
		},
	},
	pkg = { enabled = false }, -- every plugin and dependency is declared explicitly above
	rocks = { enabled = false }, -- no plugin needs luarocks
})
