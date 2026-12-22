local M = {}

-- blink.cmp is a dependency of nvim-lspconfig so it's always loaded first.
M.capabilities = require("blink.cmp").get_lsp_capabilities()

-- Servers whose hover we suppress so another client provides it instead.
-- ruff defers hover to ty (which has the type information).
local hover_disabled = { ruff = true }

-- Client ids we've already announced — LspAttach fires per (client, buffer),
-- but one toast per server instance is enough. A restart gets a new id, so it
-- re-announces.
local notified_clients = {}

-- Keymaps applied to every buffer where an LSP client attaches.
-- Navigation pickers (gd, gD, grr, gri, grt, gO, gch) route through fzf-lua
-- so multi-match definitions and references open in a floating preview window
-- instead of a bottom quickfix split (single matches still jump immediately).
-- 0.12 built-in defaults kept as-is:
--   K        → hover documentation
--   gra      → code actions
--   grn      → rename symbol
--   grx      → run codelens
--   <C-S>    → signature help (insert + select mode)

-- Show the diagnostic under the cursor first; if the cursor isn't directly on
-- an underlined token, fall back to all diagnostics on the current line.
local function open_diagnostic_float()
	local _, win = vim.diagnostic.open_float({ scope = "cursor" })
	if not win then
		vim.diagnostic.open_float({ scope = "line" })
	end
end

local function fzf()
	return require("fzf-lua")
end

-- Route LSP location queries through Neovim's native async `vim.lsp.buf.*`
-- `on_list` callback and hand the batched results to fzf-lua.
-- fzf-lua's built-in `lsp_references`/`lsp_definitions` call
-- `vim.lsp.util.locations_to_items({ x })` once per location, re-reading
-- unloaded files from disk on every hit (freezing Neovim for 10+ s on large
-- result sets such as global TS types). Neovim's `on_list` batches
-- `locations_to_items` once per client (~65 ms for 12k hits) and never blocks
-- the UI while waiting on the server.
local function lsp_pick(lsp_fn, jump1)
	local origin_win = vim.api.nvim_get_current_win()
	local origin_buf = vim.api.nvim_get_current_buf()
	local from = vim.fn.getpos(".")
	from[1] = origin_buf
	local tagname = vim.fn.expand("<cword>")

	lsp_fn(function(what)
		local items = what.items or {}
		if #items == 0 then return end

		if jump1 and #items == 1 then
			local item = items[1]
			if vim.api.nvim_win_is_valid(origin_win) then
				vim.api.nvim_set_current_win(origin_win)
				vim.fn.settagstack(origin_win, { items = { { tagname = tagname, from = from } } }, "t")
			end
			vim.cmd("normal! m'")
			local target = item.filename and vim.fn.fnamemodify(item.filename, ":p")
			local current = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":p")
			if target and target ~= current then
				vim.cmd.edit(vim.fn.fnameescape(item.filename))
			end
			vim.api.nvim_win_set_cursor(0, { item.lnum, math.max(0, (item.col or 1) - 1) })
			vim.cmd("normal! zv")
			return
		end

		local fzf_lua = fzf()
		local config = require("fzf-lua.config")
		local core = require("fzf-lua.core")
		local make_entry = require("fzf-lua.make_entry")
		local utils = require("fzf-lua.utils")

		local title = what.title and (" " .. what.title .. " ") or nil
		local opts = config.normalize_opts({
			winopts = title and { title = title, title_pos = "center" } or nil,
		}, "lsp")
		if not opts then return end
		opts.cwd = opts.cwd or utils.cwd()
		opts = core.set_fzf_field_index(opts)

		local contents = function(fzf_cb)
			coroutine.wrap(function()
				local co = coroutine.running()
				for _, item in ipairs(items) do
					if item.text then
						item.text = item.text:gsub("\r?\n", " ")
					end
					local entry = make_entry.lcol(item, opts)
					entry = make_entry.file(entry, opts)
					if entry then
						fzf_cb(entry, function(err)
							if err then return end
							coroutine.resume(co)
						end)
						coroutine.yield()
					end
				end
				fzf_cb(nil)
			end)()
		end

		fzf_lua.fzf_exec(contents, opts)
	end)
end

local function lsp_keymaps(bufnr)
	local opts = { noremap = true, silent = true, buffer = bufnr }
	vim.keymap.set("n", "gd",  function() lsp_pick(function(cb) vim.lsp.buf.definition({ on_list = cb }) end, true) end,      vim.tbl_extend("force", opts, { desc = "LSP: go to definition" }))
	vim.keymap.set("n", "gD",  function() lsp_pick(function(cb) vim.lsp.buf.declaration({ on_list = cb }) end, true) end,     vim.tbl_extend("force", opts, { desc = "LSP: go to declaration" }))
	vim.keymap.set("n", "grr", function() lsp_pick(function(cb) vim.lsp.buf.references(nil, { on_list = cb }) end, false) end, vim.tbl_extend("force", opts, { desc = "LSP: show references" }))
	vim.keymap.set("n", "gri", function() lsp_pick(function(cb) vim.lsp.buf.implementation({ on_list = cb }) end, true) end,  vim.tbl_extend("force", opts, { desc = "LSP: go to implementation" }))
	vim.keymap.set("n", "grt", function() lsp_pick(function(cb) vim.lsp.buf.type_definition({ on_list = cb }) end, true) end, vim.tbl_extend("force", opts, { desc = "LSP: go to type definition" }))
	vim.keymap.set("n", "gO",  function() fzf().lsp_document_symbols() end,                vim.tbl_extend("force", opts, { desc = "LSP: document symbols" }))
	vim.keymap.set("n", "gch", function() fzf().lsp_incoming_calls() end,                  vim.tbl_extend("force", opts, { desc = "LSP: incoming calls" }))
	vim.keymap.set("n", "gl",  open_diagnostic_float,                                      vim.tbl_extend("force", opts, { desc = "LSP: open diagnostic float" }))
	vim.keymap.set("n", "gth", function() vim.lsp.buf.typehierarchy("supertypes") end,
		vim.tbl_extend("force", opts, { desc = "LSP: type supertypes" }))
	vim.keymap.set("n", "gtH", function() vim.lsp.buf.typehierarchy("subtypes") end,
		vim.tbl_extend("force", opts, { desc = "LSP: type subtypes" }))
	-- :LspInfo was removed: nvim 0.12 ships a native :lsp command, and
	-- nvim-lspconfig's plugin file skips defining Lsp* commands when it exists.
	vim.keymap.set("n", "<leader>li", "<cmd>checkhealth vim.lsp<CR>", vim.tbl_extend("force", opts, { desc = "LSP: info (checkhealth)" }))
	-- `float = true` is deprecated in 0.12 (|deprecated-0.12|); on_jump replaces it.
	local function show_float(_, buf) vim.diagnostic.open_float({ bufnr = buf }) end
	vim.keymap.set("n", "<leader>lj", function() vim.diagnostic.jump({ count =  1, on_jump = show_float }) end,
		vim.tbl_extend("force", opts, { desc = "LSP: next diagnostic" }))
	vim.keymap.set("n", "<leader>lk", function() vim.diagnostic.jump({ count = -1, on_jump = show_float }) end,
		vim.tbl_extend("force", opts, { desc = "LSP: prev diagnostic" }))
	vim.keymap.set("n", "<leader>ls", vim.lsp.buf.signature_help,
		vim.tbl_extend("force", opts, { desc = "LSP: signature help" }))
	vim.keymap.set("n", "<leader>lq", vim.diagnostic.setloclist,
		vim.tbl_extend("force", opts, { desc = "LSP: send diagnostics to loclist" }))
end

M.setup = function()
	-- Enable codelens globally. The capability check automatically gates it per
	-- client, so no per-buffer guard is needed.
	vim.lsp.codelens.enable(true)

	local severity_icons = {
		[vim.diagnostic.severity.ERROR] = "󰅚 ",
		[vim.diagnostic.severity.WARN]  = "󰀪 ",
		[vim.diagnostic.severity.INFO]  = "󰋽 ",
		[vim.diagnostic.severity.HINT]  = "󰌶 ",
	}
	local severity_hl = {
		[vim.diagnostic.severity.ERROR] = "DiagnosticFloatingError",
		[vim.diagnostic.severity.WARN]  = "DiagnosticFloatingWarn",
		[vim.diagnostic.severity.INFO]  = "DiagnosticFloatingInfo",
		[vim.diagnostic.severity.HINT]  = "DiagnosticFloatingHint",
	}

	vim.diagnostic.config({
		-- Compact inline virtual text on non-active lines; full wrapped
		-- virtual lines directly underneath the cursor line so long messages
		-- never clip off the right edge.
		virtual_text = {
			current_line = false,
			spacing = 2,
			prefix = "●",
		},
		virtual_lines = {
			current_line = true,
			overflow = "wrap",
		},
		signs = {
			text = {
				[vim.diagnostic.severity.ERROR] = "󰅚",
				[vim.diagnostic.severity.WARN]  = "󰀪",
				[vim.diagnostic.severity.HINT]  = "󰌶",
				[vim.diagnostic.severity.INFO]  = "󰋽",
			},
		},
		update_in_insert = false,
		underline = true,
		severity_sort = true,
		float = {
			scope = "cursor",
			focusable = true,
			style = "minimal",
			source = false,
			header = "",
			prefix = function(diagnostic)
				return severity_icons[diagnostic.severity] or "● ", severity_hl[diagnostic.severity]
			end,
			suffix = function(diagnostic)
				if not diagnostic.source then return "" end
				local code = diagnostic.code and (" " .. diagnostic.code) or ""
				return ("  [%s%s]"):format(diagnostic.source, code), "Comment"
			end,
		},
	})

	-- nvim 0.12 pattern: use LspAttach autocmd instead of per-server on_attach.
	-- Fires once per (client, buffer) pair whenever an LSP client attaches.
	vim.api.nvim_create_autocmd("LspAttach", {
		group = vim.api.nvim_create_augroup("UserLspAttach", { clear = true }),
		callback = function(args)
			local client = vim.lsp.get_client_by_id(args.data.client_id)
			if not client then return end
			local bufnr = args.buf

			-- Fidget routes vim.notify to the bottom-right notification window.
			if not notified_clients[client.id] then
				notified_clients[client.id] = true
				vim.notify(("attached %s"):format(client.name), vim.log.levels.INFO, { group = "lsp" })
			end

			-- Suppress hover where another client owns it (ruff → ty).
			if hover_disabled[client.name] then
				client.server_capabilities.hoverProvider = false
			end

			-- Inlay hints (skip roslyn_ls: C# hints tend to be too noisy)
			if client.server_capabilities.inlayHintProvider and client.name ~= "roslyn_ls" then
				vim.lsp.inlay_hint.enable(true, { bufnr = bufnr })
			end

			lsp_keymaps(bufnr)
		end,
	})
end

return M
