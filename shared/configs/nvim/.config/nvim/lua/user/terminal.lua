local snacks = require("snacks")

snacks.setup({
	lazygit = {
		theme = {
			activeBorderColor = { fg = "PmenuSel", bold = true },
			searchingActiveBorderColor = { fg = "PmenuSel", bold = true },
			selectedLineBgColor = { bg = "PmenuSel" },
		},
	},
})

local M = {}

local colors = "Normal:Normal,NormalNC:Normal,FloatBorder:Normal"
local float = { position = "float", border = "rounded", backdrop = false }
local hide = { [[<c-\>]], "hide", mode = { "n", "t" }, desc = "Hide terminal" }

local function send(lhs, keys, desc)
	return { lhs, function() return keys end, mode = "t", expr = true, desc = desc }
end

local shell_keys = {
	hide = hide,
	term_normal = send("<esc>", [[<C-\><C-n>]], "Terminal: normal mode"),
	term_jk = send("jk", [[<C-\><C-n>]], "Terminal: normal mode"),
	win_left = send("<c-h>", [[<C-\><C-n><C-w>h]], "Terminal: go to left window"),
	win_down = send("<c-j>", [[<C-\><C-n><C-w>j]], "Terminal: go to lower window"),
	win_up = send("<c-k>", [[<C-\><C-n><C-w>k]], "Terminal: go to upper window"),
	win_right = send("<c-l>", [[<C-\><C-n><C-w>l]], "Terminal: go to right window"),
}

local function toggle_shell(first_id, win)
	snacks.terminal.toggle(nil, {
		count = first_id + vim.v.count1,
		auto_close = false,
		win = vim.tbl_extend("force", win, {
			keys = shell_keys,
			wo = { winbar = "", winhighlight = colors },
			on_buf = function(self)
				self:on("TermClose", function()
					self:close()
					vim.cmd.checktime()
				end, { buf = true })
			end,
		}),
	})
end

function M.float() toggle_shell(0, float) end
function M.vertical() toggle_shell(100, { position = "right", width = 90 }) end
function M.horizontal() toggle_shell(200, { position = "bottom", height = 20 }) end

function M.lazygit()
	snacks.lazygit({
		win = vim.tbl_extend("force", float, {
			keys = { hide = hide, term_normal = false },
			wo = { winhighlight = colors },
		}),
	})
end

return M
