-- Diagnostics display, LSP keymaps, and what happens when a server attaches.
-- Neovim's own defaults stay as they are: K hover, gra code action, grn rename,
-- grx codelens, <C-S> signature help.
local M = {}

local vendored = require("user.vendored")

-- References and implementations inside node_modules and the like are noise,
-- unless you are reading that code or they are all there is.
local function own_code(items)
	if vendored(vim.api.nvim_buf_get_name(0)) then return items end
	local own = vim.tbl_filter(function(item) return not vendored(item.filename or "") end, items)
	return #own > 0 and own or items
end

-- Ask through Neovim, show through fzf-lua. fzf-lua's own LSP pickers re-read a
-- file for every result, which froze the editor on very large lists.
local function pick(request, opts)
	return function()
		local win = vim.api.nvim_get_current_win()
		local from = vim.fn.getpos(".")
		from[1] = vim.api.nvim_get_current_buf()
		local tag = { tagname = vim.fn.expand("<cword>"), from = from }

		request({ on_list = function(list)
			if opts.own_code then list.items = own_code(list.items) end
			if #list.items == 0 then return end
			vim.fn.setqflist({}, " ", list)
			if opts.jump and #list.items == 1 then
				vim.fn.settagstack(win, { items = { tag } }, "t") -- so <C-t> comes back
				vim.cmd("silent cfirst")
			else
				require("fzf-lua").quickfix()
			end
		end })
	end
end

-- The diagnostic under the cursor, else everything on the line.
local function diagnostic_float()
	local _, win = vim.diagnostic.open_float({ scope = "cursor" })
	if not win then vim.diagnostic.open_float({ scope = "line" }) end
end

local function jump_diagnostic(count)
	return function()
		vim.diagnostic.jump({
			count = count,
			on_jump = function(_, buf) vim.diagnostic.open_float({ bufnr = buf }) end,
		})
	end
end

local function set_keymaps(buf)
	local function map(lhs, rhs, desc)
		vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true, desc = "LSP: " .. desc })
	end
	local lsp = vim.lsp.buf

	map("gd", pick(lsp.definition, { jump = true }), "go to definition")
	map("gD", pick(lsp.declaration, { jump = true }), "go to declaration")
	map("grt", pick(lsp.type_definition, { jump = true }), "go to type definition")
	map("gri", pick(lsp.implementation, { jump = true, own_code = true }), "go to implementation")
	map("grr", pick(function(opts) lsp.references(nil, opts) end, { own_code = true }), "show references")
	map("gO", function() require("fzf-lua").lsp_document_symbols() end, "document symbols")
	map("gch", function() require("fzf-lua").lsp_incoming_calls() end, "incoming calls")
	map("gth", function() lsp.typehierarchy("supertypes") end, "type supertypes")
	map("gtH", function() lsp.typehierarchy("subtypes") end, "type subtypes")
	map("gl", diagnostic_float, "open diagnostic float")
	map("<leader>lj", jump_diagnostic(1), "next diagnostic")
	map("<leader>lk", jump_diagnostic(-1), "prev diagnostic")
	map("<leader>lq", vim.diagnostic.setloclist, "send diagnostics to loclist")
	map("<leader>ls", lsp.signature_help, "signature help")
	map("<leader>li", "<cmd>checkhealth vim.lsp<CR>", "info (checkhealth)")
end

-- Third-party code gets no diagnostics, whoever reports them. Dropping them here
-- rather than hiding them keeps them out of Trouble and the status line too.
local function skip_vendored_diagnostics()
	local set = vim.diagnostic.set
	vim.diagnostic.set = function(ns, buf, found, opts)
		if vendored(vim.api.nvim_buf_get_name(buf)) then found = {} end
		return set(ns, buf, found, opts)
	end
end

local function configure_diagnostics()
	local severity = vim.diagnostic.severity
	local icons = { [severity.ERROR] = "󰅚", [severity.WARN] = "󰀪", [severity.INFO] = "󰋽", [severity.HINT] = "󰌶" }
	local highlights = {
		[severity.ERROR] = "DiagnosticFloatingError",
		[severity.WARN] = "DiagnosticFloatingWarn",
		[severity.INFO] = "DiagnosticFloatingInfo",
		[severity.HINT] = "DiagnosticFloatingHint",
	}

	vim.diagnostic.config({
		-- The cursor line shows its full message underneath, wrapped; every other
		-- line gets a short one at its end.
		virtual_text = { current_line = false, spacing = 2, prefix = "●" },
		virtual_lines = { current_line = true, overflow = "wrap" },
		signs = { text = icons },
		severity_sort = true,
		float = {
			scope = "cursor",
			style = "minimal",
			source = false,
			header = "",
			prefix = function(d) return icons[d.severity] .. " ", highlights[d.severity] end,
			suffix = function(d)
				if not d.source then return "" end
				return ("  [%s%s]"):format(d.source, d.code and (" " .. d.code) or ""), "Comment"
			end,
		},
	})
end

local announced = {} -- client ids: LspAttach fires once per buffer, one notice is enough

local function on_attach(args)
	local client = vim.lsp.get_client_by_id(args.data.client_id)
	if not client then return end

	if not announced[client.id] then
		announced[client.id] = true
		vim.notify("attached " .. client.name, vim.log.levels.INFO, { group = "lsp" })
	end

	-- ty has the type information, so it answers hover instead of ruff.
	if client.name == "ruff" then client.server_capabilities.hoverProvider = false end

	-- C# hints are too noisy.
	if client.server_capabilities.inlayHintProvider and client.name ~= "roslyn_ls" then
		vim.lsp.inlay_hint.enable(true, { bufnr = args.buf })
	end

	set_keymaps(args.buf)
end

function M.setup()
	configure_diagnostics()
	skip_vendored_diagnostics()
	vim.lsp.codelens.enable(true)
	vim.api.nvim_create_autocmd("LspAttach", {
		group = vim.api.nvim_create_augroup("UserLspAttach", { clear = true }),
		callback = on_attach,
	})
end

return M
