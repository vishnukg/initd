local options = {
	-- Files
	confirm = true,
	fileencoding = "utf-8",
	swapfile = false,
	undofile = true,
	writebackup = false,

	-- Search and completion
	completeopt = { "menuone", "noselect" },
	ignorecase = true,
	smartcase = true,
	pumheight = 10,

	-- Indentation
	expandtab = true,
	shiftwidth = 4,
	smartindent = true,
	tabstop = 4,

	-- Display
	cursorline = true,
	guicursor = "",
	laststatus = 3, -- reserve the global statusline row before lualine loads on VeryLazy
	number = true,
	relativenumber = true,
	scrolloff = 8,
	sidescrolloff = 8,
	showmode = false,
	signcolumn = "yes",
	smoothscroll = true,
	statusline = " ",
	termguicolors = true,
	winborder = "rounded",
	wrap = false,

	-- Windows and input
	clipboard = "unnamedplus",
	mouse = "a",
	splitbelow = true,
	splitkeep = "screen",
	splitright = true,
	timeoutlen = 500,
	updatetime = 300, -- also how long a pause is before diagnostics refresh

	-- Folds start open
	foldenable = false,
	foldlevel = 99,
}
for name, value in pairs(options) do
	vim.opt[name] = value
end
vim.opt.shortmess:append("c")
vim.opt.whichwrap:append("<,>,[,],h,l")
vim.opt.iskeyword:append("-")
vim.opt.formatoptions:remove({ "c", "r", "o" })
vim.opt.fillchars:append({ eob = " " })

local function on(name, events, callback)
	vim.api.nvim_create_autocmd(events, {
		group = vim.api.nvim_create_augroup(name, { clear = true }),
		callback = callback,
	})
end

-- Check once per read, before FileType and plugin callbacks. Keep the typing
-- and redraw paths free of filesystem calls.
on("LargeFile", "BufReadPre", function(args)
	local stat = vim.uv.fs_stat(args.file)
	vim.b[args.buf].large_file = stat ~= nil and stat.size > 512 * 1024
end)

-- Neovim reloads a file that changed on disk by itself. Say so, so an agent's
-- edit to the file on screen is not a silent change under the cursor.
on("AutoReloadNotice", "FileChangedShellPost", function(args)
	vim.notify(("%s changed on disk, reloaded"):format(vim.fn.fnamemodify(args.file, ":.")))
end)

on("YankPutFlash", { "TextYankPost", "TextPutPost" }, function()
	vim.hl.hl_op({ higroup = "Visual" })
end)

-- Another Neovim exiting at the same moment can make the ShaDa write fail.
on("ShadaRetry", "VimLeavePre", function()
	if vim.o.shadafile == "NONE" then return end
	for _ = 1, 5 do
		if pcall(vim.cmd.wshada) then
			vim.o.shadafile = "NONE" -- written: skip Neovim's own write on exit
			return
		end
	end
end)

-- Absolute numbers and no cursorline while inserting, to redraw less. Windows
-- without line numbers (terminals, pickers) are left alone.
on("InsertMode", { "InsertEnter", "InsertLeave" }, function(args)
	if not vim.wo.number then return end
	local leaving = args.event == "InsertLeave"
	vim.wo.relativenumber = leaving
	vim.wo.cursorline = leaving
end)
