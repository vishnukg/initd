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

local function lsp_keymaps(bufnr)
	local opts = { noremap = true, silent = true, buffer = bufnr }
	vim.keymap.set("n", "gd",  function() fzf().lsp_definitions({ jump1 = true }) end,     vim.tbl_extend("force", opts, { desc = "LSP: go to definition" }))
	vim.keymap.set("n", "gD",  function() fzf().lsp_declarations({ jump1 = true }) end,    vim.tbl_extend("force", opts, { desc = "LSP: go to declaration" }))
	vim.keymap.set("n", "grr", function() fzf().lsp_references({ jump1 = false }) end,     vim.tbl_extend("force", opts, { desc = "LSP: show references" }))
	vim.keymap.set("n", "gri", function() fzf().lsp_implementations({ jump1 = true }) end, vim.tbl_extend("force", opts, { desc = "LSP: go to implementation" }))
	vim.keymap.set("n", "grt", function() fzf().lsp_typedefs({ jump1 = true }) end,        vim.tbl_extend("force", opts, { desc = "LSP: go to type definition" }))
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
