local conform = require("conform")
local util = require("conform.util")

local prettier_config_files = {
	".prettierrc",
	".prettierrc.js",
	".prettierrc.cjs",
	".prettierrc.mjs",
	".prettierrc.json",
	".prettierrc.json5",
	".prettierrc.yaml",
	".prettierrc.yml",
	".prettierrc.toml",
	"prettier.config.js",
	"prettier.config.cjs",
	"prettier.config.mjs",
	"prettier.config.ts",
}

-- Per-filetype LSP formatter override. Python uses ruff's LSP directly;
-- other filetypes prefer a configured CLI formatter and fall back to native LSP.
local preferred_lsp = { python = "ruff" }

local function format_opts(bufnr, async)
	local preferred = preferred_lsp[vim.bo[bufnr].filetype]
	if preferred then
		return {
			bufnr = bufnr,
			async = async,
			timeout_ms = 3000,
			lsp_format = "only",
			filter = function(client) return client.name == preferred end,
		}
	end
	return {
		bufnr = bufnr,
		async = async,
		timeout_ms = 3000,
		lsp_format = "fallback",
	}
end

conform.setup({
	-- YAML deliberately uses yamlfmt, never prettierd.
	formatters_by_ft = {
		lua = { "stylua" },
		go = { "goimports" },
		terraform = { "terraform_fmt" },
		tf = { "terraform_fmt" },
		["terraform-vars"] = { "terraform_fmt" },
		hcl = { "terraform_fmt" },
		cs = { "csharpier" },
		toml = { "taplo" },
		yaml = { "yamlfmt" },
		javascript = { "prettierd" },
		javascriptreact = { "prettierd" },
		typescript = { "prettierd" },
		typescriptreact = { "prettierd" },
		css = { "prettierd" },
		scss = { "prettierd" },
		less = { "prettierd" },
		html = { "prettierd" },
		json = { "prettierd" },
		jsonc = { "prettierd" },
		markdown = { "prettierd" },
		["markdown.mdx"] = { "prettierd" },
		graphql = { "prettierd" },
		vue = { "prettierd" },
		svelte = { "prettierd" },
		astro = { "prettierd" },
	},
	formatters = {
		prettierd = {
			require_cwd = true,
			cwd = util.root_file(prettier_config_files),
		},
		taplo = {
			args = {
				"fmt",
				"--option", "align_entries=true",
				"--option", "align_comments=true",
				"--stdin-filepath", "$FILENAME",
				"-",
			},
		},
	},
	format_on_save = function(bufnr)
		return format_opts(bufnr, false)
	end,
})

local M = {}

function M.format(bufnr)
	bufnr = bufnr or vim.api.nvim_get_current_buf()
	local opts = format_opts(bufnr, true)
	local available = conform.list_formatters_to_run(bufnr)
	local has_lsp = false
	for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
		if client:supports_method("textDocument/formatting", bufnr)
			and (not opts.filter or opts.filter(client)) then
			has_lsp = true
			break
		end
	end
	if #available == 0 and not has_lsp then
		vim.notify("No formatter available for this buffer", vim.log.levels.WARN)
		return
	end
	conform.format(opts)
end

return M
