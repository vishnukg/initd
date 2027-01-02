-- Binaries come from mise (mise/config.toml), base configs from nvim-lspconfig,
-- and our per-server overrides from after/lsp/<server>.lua. One call for the
-- whole list, because each call re-checks every open buffer.
local servers = {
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

-- Skip large files before server discovery. Passing nil to on_dir keeps
-- Neovim's normal root_markers lookup for servers without a custom resolver.
for _, name in ipairs(servers) do
	local config = vim.lsp.config[name]
	if config then
		local root = config.root_dir
		vim.lsp.config(name, {
			root_dir = function(buf, on_dir)
				if vim.b[buf].large_file then return end
				if type(root) == "function" then return root(buf, on_dir) end
				on_dir(root)
			end,
		})
	end
end
vim.lsp.enable(servers)
