-- TypeScript 7's built-in LSP (the native Go rewrite — no more tsserver).
-- Binary choice follows lspconfig's "tsc" server: a project-local
-- node_modules/.bin/tsc (or tsgo) if it is 7.0+ (supports --lsp), else the
-- mise-provided one on PATH.
--
-- root_dir and cmd are overridden only to make that version probe ASYNC.
-- lspconfig runs `tsc --version` with :wait() inside root_dir, which blocked
-- the UI right after the first paint of every JS/TS session: 35 ms with the
-- native binary (measured), and far longer when a project carries an old
-- node-based TypeScript 5 that has to boot node just to be rejected.
-- root_dir may call on_dir later, so the probe runs in the background and
-- the server attaches when it answers.

-- Keep literal argument labels; inferred types add too much inline clutter.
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

local bin_cache = {} ---@type table<string, string> root -> binary supporting --lsp
local waiting = {} ---@type table<string, fun(root: string)[]> root -> on_dir callbacks queued behind a running probe

---Find the first candidate that is TypeScript 7+, one `--version` at a time,
---without blocking. Calls done(bin) or done(nil) on the main loop.
---@param bins string[]
---@param i integer
---@param done fun(bin: string?)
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

-- TypeScript 7 reads one shared "js/ts" section, not the typescript/javascript
-- pair tsserver used. Under the old keys these settings were silently ignored
-- and lspconfig's defaults (every type hint on) applied instead.
return {
	settings = {
		["js/ts"] = vim.tbl_extend("force", { inlayHints = inlay_hints }, code_lens),
	},
	cmd = function(dispatchers, config)
		local bin = bin_cache[(config or {}).root_dir] or "tsc"
		return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers)
	end,
	root_dir = function(bufnr, on_dir)
		-- Same root and Deno rules as lspconfig: the nearest package-manager
		-- lockfile (else .git, else cwd), unless a Deno config is closer.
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

		-- Several buffers of one project can ask while the probe is running;
		-- queue them behind it rather than probing once per buffer.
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
