-- These only appear inside other languages, so no FileType event installs them.
-- Check runtimepath instead of vim.treesitter.language.add(), which dlopens all
-- four parser libraries on every launch even for unrelated filetypes.
vim.api.nvim_create_autocmd("User", {
	group = vim.api.nvim_create_augroup("TreesitterEnsureInjected", { clear = true }),
	pattern = "VeryLazy",
	once = true,
	callback = function()
		local missing = vim.tbl_filter(
			function(lang) return #vim.api.nvim_get_runtime_file("parser/" .. lang .. ".*", false) == 0 end,
			{ "markdown_inline", "luadoc", "jsdoc", "regex" }
		)
		if #missing > 0 then require("nvim-treesitter").install(missing) end
	end,
})

local indent_disabled = { yaml = true, html = true, cs = true } -- treesitter indents these badly
local max_filesize = 512 * 1024 -- bundles and lockfiles above this stay plain, so opening them never stalls

-- Turn on highlighting, folds and indentation, installing the parser if needed.
local function attach(buf, language, retried)
	-- The buffer can be gone by the time a parser has installed.
	if not vim.api.nvim_buf_is_loaded(buf) then return end

	local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf))
	if stat and stat.size > max_filesize then
		-- Neovim 0.13's built-in ftplugins (lua, markdown) start treesitter synchronously.
		vim.treesitter.stop(buf)
		return
	end

	if not vim.treesitter.language.add(language) then
		local treesitter = require("nvim-treesitter")
		if not retried and vim.tbl_contains(treesitter.get_available(), language) then
			treesitter.install(language, { force = true }):await(function() attach(buf, language, true) end)
		end
		return
	end

	vim.treesitter.start(buf, language)
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		vim.wo[win][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
		vim.wo[win][0].foldmethod = "expr"
		vim.wo[win][0].foldlevel = 99
	end
	if not indent_disabled[vim.bo[buf].filetype] then
		vim.bo[buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
	end
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("TreesitterAttach", { clear = true }),
	callback = function(args)
		local language = vim.treesitter.language.get_lang(args.match)
		if not language then return end
		if vim.v.vim_did_enter == 1 then return attach(args.buf, language) end
		-- At startup, show the file first and colour it straight after.
		vim.schedule(function()
			attach(args.buf, language)
			vim.cmd.redraw()
		end)
	end,
})
