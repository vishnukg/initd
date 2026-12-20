local lint = require("lint")

local golangci_config_files = {
	".golangci.yml",
	".golangci.yaml",
	".golangci.toml",
	".golangci.json",
}

local stylelint_config_files = {
	".stylelintrc",
	".stylelintrc.json",
	".stylelintrc.yaml",
	".stylelintrc.yml",
	".stylelintrc.js",
	".stylelintrc.cjs",
	"stylelint.config.js",
	"stylelint.config.cjs",
	"stylelint.config.mjs",
	"stylelint.config.ts",
}

local eslint_config_files = {
	".eslintrc",
	".eslintrc.js",
	".eslintrc.cjs",
	".eslintrc.json",
	".eslintrc.yaml",
	".eslintrc.yml",
	"eslint.config.js",
	"eslint.config.mjs",
	"eslint.config.cjs",
	"eslint.config.ts",
}

-- Linters that only run when the repository declares a matching config file.
local project_configs = {
	golangcilint = golangci_config_files,
	stylelint = stylelint_config_files,
	eslint_d = eslint_config_files,
}

-- Linters that only run on save (golangci-lint is heavy; gopls covers edits).
local save_only = {
	golangcilint = true,
}

lint.linters_by_ft = {
	go = { "golangcilint" },
	yaml = { "yamllint" },
	dockerfile = { "hadolint" },
	css = { "stylelint" },
	scss = { "stylelint" },
	less = { "stylelint" },
	javascript = { "eslint_d" },
	javascriptreact = { "eslint_d" },
	typescript = { "eslint_d" },
	typescriptreact = { "eslint_d" },
	vue = { "eslint_d" },
	svelte = { "eslint_d" },
}

local function run_linters(bufnr, is_save)
	if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
		return
	end
	local ft = vim.bo[bufnr].filetype
	local configured = lint.linters_by_ft[ft]
	if not configured or #configured == 0 then
		return
	end

	local bufname = vim.api.nvim_buf_get_name(bufnr)
	if bufname == "" then
		return
	end

	local names = {}
	for _, name in ipairs(configured) do
		if is_save or not save_only[name] then
			local roots = project_configs[name]
			if not roots or vim.fs.root(bufname, roots) ~= nil then
				table.insert(names, name)
			end
		end
	end

	if #names > 0 then
		lint.try_lint(names)
	end
end

local group = vim.api.nvim_create_augroup("UserLint", { clear = true })
vim.api.nvim_create_autocmd({ "BufReadPost", "InsertLeave" }, {
	group = group,
	callback = function(args) run_linters(args.buf, false) end,
})
vim.api.nvim_create_autocmd("BufWritePost", {
	group = group,
	callback = function(args) run_linters(args.buf, true) end,
})

-- Loaded on VeryLazy: lint whichever file is already open in the current buffer.
run_linters(vim.api.nvim_get_current_buf(), false)
