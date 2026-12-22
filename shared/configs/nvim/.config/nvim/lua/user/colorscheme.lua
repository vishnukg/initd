vim.o.background = "dark"

local ok, vscode = pcall(require, "vscode")
if not ok then return end -- first start, before lazy.nvim has cloned it

local c = require("vscode.colors").get_colors()

vscode.setup({
	style = "dark",
	transparent = true,
	italic_comments = true,
	underline_links = true,
	disable_nvimtree_bg = true,
	terminal_colors = true,
	color_overrides = { vscLineNumber = "#464d53" },
	group_overrides = { Cursor = { fg = c.d_blue_60, bg = c.d_green_70, bold = true } },
})
vim.cmd.colorscheme("vscode")

-- One look for every popup, matching tmux and the status line.
local surface = "#111116"
local border = "#464d53"
local faint = "#1a1a22"
local selection = "#1c3a2e"
local accent = "#4ec994"

local popup = { fg = c.d_gray_170, bg = surface }
local popup_border = { fg = border, bg = surface }
local selected = { fg = accent, bg = selection, bold = true }
local function severity(color) return { fg = color, bg = surface, bold = true } end

for group, style in pairs({
	Visual = { bg = accent, fg = "#141414" },
	CursorLine = { bg = border, fg = "None" },
	NvimTreeCursorLine = { bg = border, fg = "None" },
	WinSeparator = { fg = faint },

	NormalFloat = popup,
	FloatBorder = popup_border,
	Pmenu = popup,
	PmenuSel = selected,

	BlinkCmpMenu = popup,
	BlinkCmpMenuBorder = popup_border,
	BlinkCmpMenuSelection = selected,
	BlinkCmpDoc = popup,
	BlinkCmpDocBorder = popup_border,

	FzfLuaNormal = popup,
	FzfLuaBorder = popup_border,
	FzfLuaTitle = { fg = accent, bg = surface, bold = true },
	FzfLuaPreviewNormal = popup,
	FzfLuaPreviewBorder = popup_border,
	FzfLuaPreviewTitle = { fg = "#9aa5ce", bg = surface, bold = true },
	FzfLuaCursorLine = { bg = selection },

	IblIndent = { fg = faint },
	IblScope = { fg = border },

	DiagnosticFloatingError = severity(c.d_red_40),
	DiagnosticFloatingWarn = severity(c.d_yellow_40),
	DiagnosticFloatingInfo = severity(c.d_blue_90),
	DiagnosticFloatingHint = severity(c.d_blue_110),
}) do
	vim.api.nvim_set_hl(0, group, style)
end
