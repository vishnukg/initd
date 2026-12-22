-- Python linting, formatting and import sorting. ty does the type checking and
-- answers hover (lsp/handlers.lua). Why each choice was made: docs/nvim.md.

-- ty reports these too (undefined name, unused variable); show each once.
local ty_owned = { "F821", "F841" }

-- Added when the project states no ruff rules of its own.
local default_rules = {
	"B", -- likely bugs: mutable defaults, bare except
	"SIM", -- simpler ways to write it
	"UP", -- newer syntax for the project's Python version
}

local function has_ruff_config(root)
	for _, name in ipairs({ "ruff.toml", ".ruff.toml" }) do
		if vim.uv.fs_stat(root .. "/" .. name) then
			return true
		end
	end

	local pyproject = root .. "/pyproject.toml"
	if not vim.uv.fs_stat(pyproject) then
		return false
	end

	-- An unreadable file counts as "no rules"; an error here would stop ruff starting.
	local ok, declared = pcall(function()
		-- [tool.ruff], [tool.ruff.lint], ...
		for line in io.lines(pyproject) do
			if line:match("^%s*%[tool%.ruff[%.%]]") then
				return true
			end
		end
		return false
	end)

	return ok and declared
end

return {
	before_init = function(params, config)
		local lint = { ignore = ty_owned }

		if not (config.root_dir and has_ruff_config(config.root_dir)) then
			lint.extendSelect = default_rules
		end

		params.initializationOptions = { settings = { lint = lint } }
	end,

	-- ruff rejects a plain {}, which would be sent as a JSON array.
	init_options = { settings = vim.empty_dict() },
}
