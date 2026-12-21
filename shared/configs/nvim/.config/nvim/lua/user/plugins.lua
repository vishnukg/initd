-- Bootstrap lazy.nvim if not already installed
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
	local result = vim.fn.system({
		"git", "clone", "--filter=blob:none",
		"https://github.com/folke/lazy.nvim.git",
		"--branch=stable", lazypath,
	})
	if vim.v.shell_error ~= 0 then
		error("Failed to install lazy.nvim:\n" .. result)
	end
end
vim.opt.rtp:prepend(lazypath)

return require("lazy").setup({

	-- ── Colorscheme ───────────────────────────────────────────────────────────
	{
		"Mofiqul/vscode.nvim",
		lazy = false,
		priority = 1000, -- load before everything else so colors are set first
		config = function() require("user.colorscheme") end,
	},

	-- ── UI Enhancements ───────────────────────────────────────────────────────
	{
		"nvim-tree/nvim-tree.lua",
		version = "*",
		cmd = { "NvimTreeToggle", "NvimTreeFocus", "NvimTreeOpen" },
		dependencies = { "nvim-tree/nvim-web-devicons" },
		init = function()
			-- netrw is disabled, so opening a directory must also load the tree.
			-- Keep ordinary file startup lazy; after loading, nvim-tree owns
			-- subsequent directory events through its hijack_directories handler.
			vim.api.nvim_create_autocmd("BufEnter", {
				group = vim.api.nvim_create_augroup("NvimTreeDirectoryLoad", { clear = true }),
				nested = true,
				callback = function(args)
					if vim.fn.isdirectory(args.file) ~= 1 then return end
					vim.api.nvim_del_autocmd(args.id)
					require("nvim-tree.api").tree.open({ path = args.file })
				end,
			})
		end,
		config = function() require("user.nvimtree") end,
	},
	{
		"nvim-lualine/lualine.nvim",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		event = "UIEnter",
		config = function() require("user.lualine") end,
	},
	{
		"lukas-reineke/indent-blankline.nvim",
		main = "ibl",
		opts = { indent = { char = "╎" } },
		-- After the first paint, like gitsigns and lspconfig: indent guides
		-- don't need to block initial buffer rendering (~3 ms).
		event = "VeryLazy",
	},

	-- ── Fuzzy Finder ──────────────────────────────────────────────────────────
	{
		"ibhagwan/fzf-lua",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		cmd = "FzfLua",
		config = function() require("user.fzf") end,
	},

	-- ── Treesitter ────────────────────────────────────────────────────────────
	{
		"nvim-treesitter/nvim-treesitter",
		-- The main-branch rewrite does not support lazy-loading. Loading it at
		-- startup also guarantees the FileType attach autocmd is always present.
		lazy = false,
		cmd = { "TSUpdate", "TSInstall", "TSUninstall", "TSModuleInfo" },
		build = ":TSUpdate",
		config = function()
			require("user.treesitter")
		end,
	},

	-- ── Autopairs ─────────────────────────────────────────────────────────────
	{
		"windwp/nvim-autopairs",
		event = "InsertEnter",
		config = function() require("user.autopairs") end,
	},

	-- ── Terminal ──────────────────────────────────────────────────────────────
	{
		"akinsho/toggleterm.nvim",
		keys = {
			{ [[<c-\>]], desc = "Toggle floating terminal" },
			{ "<leader>tv", desc = "Toggle vertical terminal" },
			{ "<leader>th", desc = "Toggle horizontal terminal" },
			{ "<leader>gt", desc = "Toggle lazygit" },
		},
		config = function() require("user.toggleterm") end,
	},

	-- ── Git ───────────────────────────────────────────────────────────────────
	{ "tpope/vim-fugitive", cmd = { "Git", "G" } },
	{
		"lewis6991/gitsigns.nvim",
		-- After the first paint, not BufReadPre: its signs come from an async
		-- git call anyway, so loading it (~4 ms) ahead of the file only delayed
		-- the file. setup() attaches to buffers that are already open.
		event = "VeryLazy",
		config = function() require("user.gitsigns") end,
	},

	-- ── Search and Replace ────────────────────────────────────────────────────
	{
		"MagicDuck/grug-far.nvim",
		-- Keymaps in keymaps.lua require("grug-far") directly, which triggers
		-- lazy.nvim's load-on-require; no need to load it on every session.
		lazy = true,
		cmd = "GrugFar",
		config = function() require("grug-far").setup({}) end,
	},

	-- ── Completion ────────────────────────────────────────────────────────────
	-- blink.cmp replaces nvim-cmp + LuaSnip + cmp-* sources with a single
	-- Rust-backed fuzzy engine and native vim.snippet expansion, eliminating
	-- the ~43 ms first-InsertEnter stall. Pinned to v1.* for stability.
	-- Loaded on VeryLazy alongside nvim-lspconfig (which reads its LSP
	-- capabilities via blink.cmp.get_lsp_capabilities() after first paint).
	{
		"saghen/blink.cmp",
		version = "1.*",
		event = "VeryLazy",
		dependencies = { "rafamadriz/friendly-snippets" },
		config = function() require("user.cmp") end,
	},

	-- ── LSP ecosystem ─────────────────────────────────────────────────────────
	-- LSP servers + lint/format tools are managed by mise (mise/config.toml).
	-- nvim-lspconfig just enables them.
	-- blink.cmp is listed here so LSP capabilities are ready before server
	-- configs run (handlers.lua calls blink.cmp.get_lsp_capabilities()).
	{
		"neovim/nvim-lspconfig",
		-- After the first paint, not BufReadPre: everything LSP produces arrives
		-- asynchronously regardless, and vim.lsp.enable attaches to buffers that
		-- are already open.
		event = "VeryLazy",
		dependencies = {
			"saghen/blink.cmp",
			-- LSP progress UI
			{
				"j-hui/fidget.nvim",
				config = function() require("user.fidget") end,
			},
		},
		config = function() require("user.lsp") end,
	},

	-- ── Formatting & Linting ──────────────────────────────────────────────────
	{
		"stevearc/conform.nvim",
		event = "BufWritePre",
		cmd = "ConformInfo",
		config = function() require("user.conform") end,
	},
	{
		"mfussenegger/nvim-lint",
		event = "VeryLazy",
		config = function() require("user.lint") end,
	},

	-- ── Testing ───────────────────────────────────────────────────────────────
	{
		"nvim-neotest/neotest",
		-- Global keymaps require("neotest") on first use, which lazy.nvim uses
		-- as the load trigger. Avoid loading every test adapter on each code file.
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

	-- ── Markdown ──────────────────────────────────────────────────────────────
	{
		"MeanderingProgrammer/render-markdown.nvim",
		dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-tree/nvim-web-devicons" },
		-- BufReadPre on *.md rather than ft = "markdown": lazy.nvim re-fires the
		-- FileType event after an ft-triggered load, which re-ran the markdown
		-- ftplugin and, on that second pass, sourced Neovim's legacy markdown
		-- syntax plus the html/css/xml/javascript/yaml syntax files it pulls in
		-- (~16 ms) even though treesitter was already highlighting. Loading
		-- before FileType is set means it fires once and legacy syntax is
		-- skipped, as Neovim does when treesitter is active.
		event = { "BufReadPre *.md", "BufNewFile *.md" },
		opts = {
			enabled = true,
			-- latex off: no LaTeX parser/renderer (utftex, latex2text) is
			-- installed, and the healthcheck warns for as long as it is enabled.
			latex = { enabled = false },
			-- Use the in-process LSP completion source so markdown attach does
			-- not eagerly require the completion plugin before first paint;
			-- blink.cmp still picks it up via LSP automatically.
			completions = { lsp = { enabled = true } },
		},
	},

	-- ── Language-specific ─────────────────────────────────────────────────────
	-- OpenFGA authorization models
	{
		"hedengran/fga.nvim",
		ft = { "fga" },
		opts = { install_treesitter_grammar = true },
	},

	-- Test coverage overlay
	{
		"andythigpen/nvim-coverage",
		dependencies = { "nvim-lua/plenary.nvim" },
		config = function() require("user.coverage") end,
		cmd = {
			"Coverage", "CoverageLoad", "CoverageLoadLcov", "CoverageShow",
			"CoverageHide", "CoverageToggle", "CoverageClear", "CoverageSummary",
		},
	},

	-- Go: struct tags, if-err, impl
	{
		"olexsmir/gopher.nvim",
		cmd = {
			"GopherLog", "GoIfErr", "GoCmt", "GoImpl", "GoInstallDeps",
			"GoInstallDepsSync", "GoTagAdd", "GoTagRm", "GoTagClear",
			"GoJson", "GoTestAdd", "GoTestsAll", "GoTestsExp", "GoMod",
			"GoGet", "GoWork", "GoGenerate",
		},
		-- Its helper binaries (gomodifytags, impl, iferr, gotests, json2go) are
		-- mise tools, like every other nvim dependency — no :GoInstallDeps build step.
		config = function() require("user.gopher") end,
	},

	-- Surround — manipulate surrounding characters (ys, cs, ds)
	{
		"kylechui/nvim-surround",
		version = "*",
		event = "VeryLazy",
		config = function() require("nvim-surround").setup({}) end,
	},

	-- Diagnostics list
	{
		"folke/trouble.nvim",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		cmd = "Trouble",
		opts = {},
	},
}, {
	performance = {
		rtp = {
			disabled_plugins = {
				"gzip",
				"netrwPlugin",
				"rplugin",
				"spellfile",
				"tarPlugin",
				"tohtml",
				"tutor",
				"zipPlugin",
			},
		},
	},
	-- No plugin in this config requires luarocks (lazy's healthcheck confirms
	-- "no plugins require luarocks"). Disabling it stops lazy from trying to
	-- bootstrap a hererocks/luarocks toolchain — which otherwise shows up as a
	-- spurious ERROR in :checkhealth lazy.
	rocks = { enabled = false },
})
