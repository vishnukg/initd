-- Binaries come from mise (mise/config.toml), base configs from nvim-lspconfig,
-- and our per-server overrides from after/lsp/<server>.lua. One call for the
-- whole list, because each call re-checks every open buffer.
vim.lsp.enable({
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
})
