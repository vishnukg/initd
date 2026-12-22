local options = {
	backup = false,
	clipboard = "unnamedplus",
	cmdheight = 1,
	completeopt = { "menuone", "noselect" },
	conceallevel = 0,
	confirm = true,
	fileencoding = "utf-8",
	hlsearch = true,
	ignorecase = true,
	mouse = "a",
	pumheight = 10,
	showmode = false,
	smartcase = true,
	smartindent = true,
	smoothscroll = true,
	splitbelow = true,
	splitkeep = "screen",
	splitright = true,
	swapfile = false,
	termguicolors = true,
	timeoutlen = 300,
	undofile = true,
	updatetime = 300,
	writebackup = false,
	expandtab = true,
	shiftwidth = 4,
	tabstop = 4,
	cursorline = true,
	number = true,
	relativenumber = true,
	numberwidth = 4,
	signcolumn = "yes",
	wrap = false,
	scrolloff = 8,
	sidescrolloff = 8,
	guifont = "monospace:h17",
	guicursor = "",
	autoread = true,
}
vim.opt.shortmess:append("c")

-- Neovim has no built-in detection for .bru; without this syntax/bru.vim never loads.
vim.filetype.add({ extension = { bru = "bru" } })

-- Auto-reload buffers when files change on disk (e.g. changed by Claude/Copilot)
-- TermClose/TermLeave catch changes made from a terminal inside nvim (toggleterm)
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "TermClose", "TermLeave" }, {
	group = vim.api.nvim_create_augroup("AutoReload", { clear = true }),
	pattern = "*",
	callback = function()
		if vim.fn.mode() ~= "c" then
			vim.cmd("checktime")
		end
	end,
})

-- Say so when a buffer was reloaded because something else rewrote the file,
-- so an agent's edit to the file on screen is not a silent change under the
-- cursor. Fires after the reload; a buffer with unsaved changes is never
-- reloaded automatically and still gets Neovim's own prompt.
vim.api.nvim_create_autocmd("FileChangedShellPost", {
	group = vim.api.nvim_create_augroup("AutoReloadNotice", { clear = true }),
	callback = function(args)
		vim.notify(("%s changed on disk, reloaded"):format(vim.fn.fnamemodify(args.file, ":.")))
	end,
})

vim.api.nvim_create_autocmd({ "TextYankPost", "TextPutPost" }, {
	group = vim.api.nvim_create_augroup("YankPutFlash", { clear = true }),
	callback = function() vim.hl.hl_op({ higroup = "Visual" }) end,
})

vim.api.nvim_create_autocmd("VimLeavePre", {
	group = vim.api.nvim_create_augroup("ShadaRetry", { clear = true }),
	callback = function()
		if vim.o.shadafile == "NONE" then return end
		for _ = 1, 5 do
			if pcall(vim.cmd.wshada) then
				vim.o.shadafile = "NONE"
				return
			end
		end
	end,
})

for k, v in pairs(options) do
	vim.opt[k] = v
end

vim.opt.whichwrap:append("<,>,[,],h,l")
vim.opt.foldenable = false
vim.opt.foldlevel = 99
vim.opt.iskeyword:append("-")
vim.opt.formatoptions:remove({ "c", "r", "o" })
vim.opt.fillchars:append({ eob = " " })
vim.o.winborder = "rounded"

-- Insert mode: use absolute line numbers and no cursorline to reduce redraws.
-- Guard on vim.wo.number so non-numbered windows (terminals, pickers, floats)
-- don't gain relative numbers and a cursorline when leaving insert mode.
local insert_mode_group = vim.api.nvim_create_augroup("InsertMode", { clear = true })
vim.api.nvim_create_autocmd("InsertEnter", {
	group = insert_mode_group,
	callback = function()
		if vim.wo.number then
			vim.wo.relativenumber = false
			vim.wo.cursorline = false
		end
	end,
})
vim.api.nvim_create_autocmd("InsertLeave", {
	group = insert_mode_group,
	callback = function()
		if vim.wo.number then
			vim.wo.relativenumber = true
			vim.wo.cursorline = true
		end
	end,
})
