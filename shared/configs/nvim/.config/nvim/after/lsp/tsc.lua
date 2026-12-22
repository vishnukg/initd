-- TypeScript 7's own language server. Same binary choice as nvim-lspconfig: the
-- project's tsc if it is 7.0 or newer, else the one from mise. Only the version
-- check differs: here it runs in the background, so it never holds up the editor.

-- Inferred types add too much clutter; keep only literal argument names.
local inlay_hints = {
	parameterNames = {
		enabled = "literals",
		suppressWhenArgumentMatchesName = true,
	},
	parameterTypes = { enabled = false },
	variableTypes = { enabled = false },
	propertyDeclarationTypes = { enabled = false },
	functionLikeReturnTypes = { enabled = false },
	enumMemberValues = { enabled = true },
}

local code_lens = {
	referencesCodeLens = {
		enabled = true,
		showOnAllFunctions = true,
	},
	implementationsCodeLens = {
		enabled = true,
	},
}

local bin_cache = {} -- root -> binary
local waiting = {} -- root -> on_dir callbacks waiting for a running check

-- Call done with the first binary that is TypeScript 7 or newer, or with nil.
local function probe(bins, i, done)
	local bin = bins[i]
	if not bin then return done(nil) end
	if vim.fn.executable(bin) ~= 1 then return probe(bins, i + 1, done) end

	vim.system({ bin, "--version" }, { text = true }, vim.schedule_wrap(function(out)
		local version = vim.version.parse(out.stdout or "")
		if out.code == 0 and version and version.major >= 7 then
			done(bin)
		else
			probe(bins, i + 1, done)
		end
	end))
end

return {
	settings = {
		["js/ts"] = vim.tbl_extend("force", { inlayHints = inlay_hints }, code_lens),
	},
	cmd = function(dispatchers, config)
		local bin = bin_cache[(config or {}).root_dir] or "tsc"
		return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers)
	end,
	root_dir = function(bufnr, on_dir)
		-- Same root and Deno rules as nvim-lspconfig.
		local project_root = vim.fs.root(bufnr, {
			{ "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock" },
			{ ".git" },
		})
		local deno_root = vim.fs.root(bufnr, { "deno.json", "deno.jsonc" })
		local deno_lock_root = vim.fs.root(bufnr, { "deno.lock" })
		if deno_lock_root and (not project_root or #deno_lock_root > #project_root) then return end
		if deno_root and (not project_root or #deno_root >= #project_root) then return end

		local root = project_root or vim.fn.getcwd()
		if bin_cache[root] then return on_dir(root) end

		if waiting[root] then
			table.insert(waiting[root], on_dir)
			return
		end
		waiting[root] = { on_dir }

		local bins = {}
		for _, bin in ipairs({ "tsc", "tsgo" }) do
			bins[#bins + 1] = vim.fs.joinpath(root, "node_modules/.bin", bin)
			bins[#bins + 1] = bin
		end

		probe(bins, 1, function(bin)
			local callbacks = waiting[root]
			waiting[root] = nil
			if not bin then
				vim.notify("tsc: no binary supporting `--lsp` found (requires TypeScript 7.0+)", vim.log.levels.WARN)
				return
			end
			bin_cache[root] = bin
			for _, callback in ipairs(callbacks) do
				callback(root)
			end
		end)
	end,
}
