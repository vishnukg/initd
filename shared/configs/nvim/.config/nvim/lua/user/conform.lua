local vendored = require("user.vendored")

local formatters_by_ft = {
	lua = { "stylua" },
	go = { "goimports" },
	cs = { "csharpier" },
	toml = { "taplo" },
	yaml = { "yamlfmt" }, -- not prettierd, on purpose
	python = { lsp_format = "prefer", name = "ruff" }, -- ruff's language server
}
for _, ft in ipairs({ "terraform", "tf", "terraform-vars", "hcl" }) do
	formatters_by_ft[ft] = { "terraform_fmt" }
end
for _, ft in ipairs({
	"javascript", "javascriptreact", "typescript", "typescriptreact",
	"css", "scss", "less", "html", "json", "jsonc", "graphql",
	"markdown", "markdown.mdx", "vue", "svelte", "astro",
}) do
	formatters_by_ft[ft] = { "prettierd" }
end

require("conform").setup({
	formatters_by_ft = formatters_by_ft,
	-- With no formatter for a filetype, use its language server.
	default_format_opts = { lsp_format = "fallback", timeout_ms = 3000 },
	formatters = {
		-- Only in projects with one of these prettier config files.
		prettierd = {
			require_cwd = true,
			cwd = require("conform.util").root_file({
				".prettierrc", ".prettierrc.js", ".prettierrc.cjs", ".prettierrc.mjs", ".prettierrc.json",
				".prettierrc.json5", ".prettierrc.yaml", ".prettierrc.yml", ".prettierrc.toml",
				"prettier.config.js", "prettier.config.cjs", "prettier.config.mjs", "prettier.config.ts",
			}),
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
	format_on_save = function(buf)
		if vim.b[buf].large_file or vendored(vim.api.nvim_buf_get_name(buf)) then return end
		return {}
	end,
})
