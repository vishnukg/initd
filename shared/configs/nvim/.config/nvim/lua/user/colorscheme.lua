vim.o.background = "dark"

local ok, vscode = pcall(require, "vscode")
if not ok then return end

local c = require("vscode.colors").get_colors()

vscode.setup({
	style = "dark",
	transparent = true,
	italic_comments = true,
	underline_links = true,
	disable_nvimtree_bg = true,
	terminal_colors = true,
	color_overrides = {
		vscLineNumber = "#464d53",
	},
	group_overrides = {
		Cursor = { fg = c.d_blue_60, bg = c.d_green_70, bold = true },
	},
})

vim.cmd.colorscheme("vscode")

vim.api.nvim_set_hl(0, "Visual", { bg = "#4ec994", fg = "#141414" })
vim.api.nvim_set_hl(0, "CursorLine", { bg = "#464d53", fg = "None" })
vim.api.nvim_set_hl(0, "NvimTreeCursorLine", { bg = "#464d53", fg = "None" })
vim.api.nvim_set_hl(0, "PmenuSel", { bg = "#4da9ff", fg = "None" })

-- ===== Floating window styling =====
-- vscode.nvim's palette uses d_* keys (d_black_10, d_red_40, ...); the old
-- vsc* names evaluate to nil and would clear the foreground/background colors.
vim.api.nvim_set_hl(0, "FloatBorder", { fg = c.d_gray_160, bg = c.d_black_10, bold = true })
vim.api.nvim_set_hl(0, "NormalFloat", { fg = c.d_gray_170, bg = c.d_black_10 })

-- Diagnostics floats
vim.api.nvim_set_hl(0, "DiagnosticFloatingError", { fg = c.d_red_40, bg = c.d_black_10, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingWarn",  { fg = c.d_yellow_40, bg = c.d_black_10, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingInfo",  { fg = c.d_blue_90, bg = c.d_black_10, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingHint",  { fg = c.d_blue_110, bg = c.d_black_10, bold = true })
