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

-- ===== Unified UI surfaces (matches tmux & lualine palette) =====
-- vscode.nvim's palette uses d_* keys (d_black_10, d_red_40, ...); the old
-- vsc* names evaluate to nil and would clear the foreground/background colors.
local surface = "#111116"
local border  = "#464d53"
local sep     = "#1a1a22"
local sel_bg  = "#1c3a2e"
local accent  = "#4ec994"

vim.api.nvim_set_hl(0, "NormalFloat", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "FloatBorder", { fg = border, bg = surface })
vim.api.nvim_set_hl(0, "WinSeparator", { fg = sep })
vim.api.nvim_set_hl(0, "Pmenu", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "PmenuSel", { fg = accent, bg = sel_bg, bold = true })

-- blink.cmp completion popup & docs
vim.api.nvim_set_hl(0, "BlinkCmpMenu", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "BlinkCmpMenuBorder", { fg = border, bg = surface })
vim.api.nvim_set_hl(0, "BlinkCmpMenuSelection", { fg = accent, bg = sel_bg, bold = true })
vim.api.nvim_set_hl(0, "BlinkCmpDoc", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "BlinkCmpDocBorder", { fg = border, bg = surface })

-- fzf-lua floating picker & preview
vim.api.nvim_set_hl(0, "FzfLuaNormal", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "FzfLuaBorder", { fg = border, bg = surface })
vim.api.nvim_set_hl(0, "FzfLuaTitle", { fg = accent, bg = surface, bold = true })
vim.api.nvim_set_hl(0, "FzfLuaPreviewNormal", { fg = c.d_gray_170, bg = surface })
vim.api.nvim_set_hl(0, "FzfLuaPreviewBorder", { fg = border, bg = surface })
vim.api.nvim_set_hl(0, "FzfLuaPreviewTitle", { fg = "#9aa5ce", bg = surface, bold = true })
vim.api.nvim_set_hl(0, "FzfLuaCursorLine", { bg = sel_bg })

-- indent-blankline: subtle inactive guides, clearer active scope
vim.api.nvim_set_hl(0, "IblIndent", { fg = sep })
vim.api.nvim_set_hl(0, "IblScope",  { fg = border })

-- Diagnostics floats
vim.api.nvim_set_hl(0, "DiagnosticFloatingError", { fg = c.d_red_40, bg = surface, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingWarn",  { fg = c.d_yellow_40, bg = surface, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingInfo",  { fg = c.d_blue_90, bg = surface, bold = true })
vim.api.nvim_set_hl(0, "DiagnosticFloatingHint",  { fg = c.d_blue_110, bg = surface, bold = true })
