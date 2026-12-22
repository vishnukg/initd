-- LSP servers — binaries are provided by mise (see mise/config.toml).
-- Per-server overrides live in after/lsp/<server>.lua so Neovim merges them
-- on top of nvim-lspconfig's base lsp/<server>.lua configs automatically.
local lsp_servers = {
	"lua_ls",
	"html",
	"tsc",
	"ty",
	"ruff",
	"bashls",
	"jsonls",
	"gopls",
	"yamlls",
	"emmet_language_server",
	"taplo",
	"terraformls",
	"roslyn_ls",
	"dockerls",
}

local handlers = require("user.lsp.handlers")

-- Shared capabilities applied to every server; after/lsp/*.lua files merge on
-- top automatically when enabled.
vim.lsp.config("*", { capabilities = handlers.capabilities })

-- One enable call for the whole list: each call re-runs the attach check for
-- every open buffer, so fourteen separate calls did that fourteen times.
vim.lsp.enable(lsp_servers)
