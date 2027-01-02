local lint = require("lint")
local vendored = require("user.vendored")

-- eslint_d exits with this Neovim, or after 15 idle minutes.
vim.env.ESLINT_D_PPID = vim.fn.getpid()
vim.env.ESLINT_D_IDLE = 15

lint.linters_by_ft = {
	go = { "golangcilint" },
	yaml = { "yamllint" },
	dockerfile = { "hadolint" },
}
for _, ft in ipairs({ "css", "scss", "less" }) do
	lint.linters_by_ft[ft] = { "stylelint" }
end
for _, ft in ipairs({ "javascript", "javascriptreact", "typescript", "typescriptreact", "vue", "svelte" }) do
	lint.linters_by_ft[ft] = { "eslint_d" }
end

-- These run only in a project that has a config file matching one of the patterns.
local config_files = {
	golangcilint = { "^%.golangci%." },
	stylelint = { "^%.stylelintrc", "^stylelint%.config%." },
	eslint_d = { "^%.eslintrc", "^eslint%.config%." },
}

-- Too slow to run while editing; gopls covers that.
local save_only = { golangcilint = true }

-- tsc reports syntax errors as you type. Drop eslint's "Parsing error" copy,
-- which stays on screen until the next lint.
local eslint = lint.linters.eslint_d
local parse = eslint.parser
eslint.parser = function(output, buf, cwd)
	local found = parse(output, buf, cwd)
	if #vim.lsp.get_clients({ bufnr = buf, name = "tsc" }) == 0 then return found end
	return vim.tbl_filter(function(d) return not vim.startswith(d.message, "Parsing error") end, found)
end

-- Cache project-config lookups per (linter, directory); cleared on save so a
-- newly added or removed config file takes effect without restarting.
local config_cache = {}
local function configured(name, path)
	local patterns = config_files[name]
	if not patterns then return true end
	local key = name .. "\0" .. vim.fs.dirname(path)
	local cached = config_cache[key]
	if cached ~= nil then return cached end
	local found = vim.fs.root(path, function(file)
		return vim.iter(patterns):any(function(pattern) return file:find(pattern) ~= nil end)
	end) ~= nil
	config_cache[key] = found
	return found
end

local function run(buf, saved)
	if saved then config_cache = {} end
	local linters = lint.linters_by_ft[vim.bo[buf].filetype]
	if not linters or vim.b[buf].large_file then return end

	local path = vim.api.nvim_buf_get_name(buf)
	if path == "" or vim.bo[buf].buftype ~= "" or vendored(path) then return end

	-- Nothing changed since the last run: a pause or <Esc> without an edit.
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	if not saved and vim.b[buf].linted_tick == tick then return end
	vim.b[buf].linted_tick = tick

	local names = vim.tbl_filter(function(name)
		return (saved or not save_only[name]) and configured(name, path)
	end, linters)
	if #names > 0 then lint.try_lint(names) end
end

-- Editing a line removes its linter messages straight away; the next run puts
-- back any that still apply.
local function forget_edited_line(buf)
	local linters = lint.linters_by_ft[vim.bo[buf].filetype]
	if not linters or vim.b[buf].large_file then return end
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	for _, name in ipairs(linters) do
		local ns = lint.get_namespace(name)
		-- count checks overlapping ranges without copying every diagnostic.
		if next(vim.diagnostic.count(buf, { namespace = ns, lnum = row })) then
			local all = vim.diagnostic.get(buf, { namespace = ns })
			local rest = vim.tbl_filter(function(d) return row < d.lnum or row > (d.end_lnum or d.lnum) end, all)
			vim.diagnostic.set(ns, buf, rest)
		end
	end
end

local group = vim.api.nvim_create_augroup("UserLint", { clear = true })
local function on(events, callback)
	vim.api.nvim_create_autocmd(events, { group = group, callback = function(args) callback(args.buf) end })
end

-- CursorHold(I) is a pause of 'updatetime' (300 ms), in normal or insert mode.
on({ "BufReadPost", "InsertLeave", "CursorHold", "CursorHoldI" }, function(buf) run(buf, false) end)
on("BufWritePost", function(buf) run(buf, true) end)
on({ "TextChanged", "TextChangedI" }, forget_edited_line)

-- This file loads after the first paint, so lint what is already open.
run(vim.api.nvim_get_current_buf(), false)
