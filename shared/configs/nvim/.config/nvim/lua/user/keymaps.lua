-- Global keymaps. LSP ones are set per buffer in lsp/handlers.lua, git hunk ones
-- in gitsigns.lua. Plugin keys call require() inside a function: that is what
-- loads the plugin on first use.
local function map(mode, lhs, rhs, desc)
	vim.keymap.set(mode, lhs, rhs, { silent = true, desc = desc })
end

-- ── Editing ───────────────────────────────────────────────────────────────────
map("i", "jk", "<ESC>", "Exit insert mode")
map("i", "kj", "<ESC>", "Exit insert mode")
map("", "<leader><leader>", "<cmd>wa<cr>", "Save all buffers")
map("n", "q", "<Nop>") -- no accidental macros
map("v", "<", "<gv", "Indent left (stay in visual)")
map("v", ">", ">gv", "Indent right (stay in visual)")
map("v", "<A-j>", ":m '>+1<CR>gv=gv", "Move selection down")
map("v", "<A-k>", ":m '<-2<CR>gv=gv", "Move selection up")
map("v", "p", '"_dP', "Paste without yanking replaced text")

for arrow, key in pairs({ Left = "h", Right = "l", Up = "k", Down = "j" }) do
	map("n", "<" .. arrow .. ">", (':echoe "Use %s"<cr>'):format(key))
end

-- ── Windows, buffers, tabs ────────────────────────────────────────────────────
map("n", "<A-Up>", ":resize +2<CR>", "Resize: taller")
map("n", "<A-Down>", ":resize -2<CR>", "Resize: shorter")
map("n", "<A-Left>", ":vertical resize -2<CR>", "Resize: narrower")
map("n", "<A-Right>", ":vertical resize +2<CR>", "Resize: wider")
map("n", "<C-w><lt>", ":vertical resize -2<CR>", "Resize: narrower")
map("n", "<C-w>>", ":vertical resize +2<CR>", "Resize: wider")
map("n", "<S-l>", ":bnext<CR>", "Next buffer")
map("n", "<S-h>", ":bprevious<CR>", "Prev buffer")
map("n", "<leader>nt", "<cmd>tabnew<CR>", "New tab")
map("n", "<leader>df", ":windo diffthis<CR>", "Diff split buffers")

-- ── Files and search ──────────────────────────────────────────────────────────
map("n", "<C-g>", function() require("nvim-tree.api").tree.toggle() end, "Toggle file tree")
map("n", "<leader>ff", function() require("fzf-lua").files() end, "FZF: find files")
map("n", "<leader>fg", function() require("fzf-lua").live_grep() end, "FZF: live grep")
map("n", "<leader>fb", function() require("fzf-lua").buffers() end, "FZF: buffers")
map("n", "<leader>fs", function() require("fzf-lua").git_status() end, "FZF: changed files (git status)")
map("n", "<leader>sp", function() require("grug-far").open() end, "Search & replace")
map("n", "<leader>sw", function()
	require("grug-far").open({ prefills = { search = vim.fn.expand("<cword>") } })
end, "Search & replace word")

-- ── Agent hand-off ────────────────────────────────────────────────────────────
-- Copy a file mention (@path or @path#L10-20) to paste into an agent's prompt.
local function copy_mention(first, last)
	local path = vim.fn.expand("%:.")
	if path == "" then return end
	local mention = "@" .. path
	if first then mention = mention .. "#L" .. first .. (last ~= first and "-" .. last or "") end
	vim.fn.setreg("+", mention)
	vim.notify("Copied " .. mention)
end
map("n", "<leader>yp", function() copy_mention() end, "Copy file reference for an agent")
map("n", "<leader>yr", function()
	local line = vim.fn.line(".")
	copy_mention(line, line)
end, "Copy file:line reference for an agent")
map("x", "<leader>yr", function()
	local a, b = vim.fn.line("v"), vim.fn.line(".")
	copy_mention(math.min(a, b), math.max(a, b))
end, "Copy file:lines reference for an agent")

-- ── Code ──────────────────────────────────────────────────────────────────────
map("n", "<leader>fm", function()
	if not require("conform").format({ async = true }) then
		vim.notify("No formatter for this buffer", vim.log.levels.WARN)
	end
end, "LSP: format buffer")
map("n", "<leader>xx", function() require("trouble").toggle("diagnostics") end, "Trouble: workspace diagnostics")
map("n", "<leader>xd", function()
	require("trouble").toggle({ mode = "diagnostics", filter = { buf = 0 } })
end, "Trouble: buffer diagnostics")
map("n", "<leader>vm", "<cmd>RenderMarkdown toggle<CR>", "Toggle markdown rendering")

-- ── Tests and coverage ────────────────────────────────────────────────────────
map("n", "<leader>tr", function() require("neotest").run.run() end, "Test: run nearest")
map("n", "<leader>tf", function() require("neotest").run.run(vim.fn.expand("%")) end, "Test: run file")
map("n", "<leader>ts", function() require("neotest").summary.toggle() end, "Test: toggle summary")
map("n", "<leader>to", function() require("neotest").output.open({ enter = true }) end, "Test: show output")
map("n", "gcv", "<cmd>Coverage<CR>", "Coverage: load & show")
map("n", "<leader>cvs", "<cmd>CoverageSummary<CR>", "Coverage: summary")
map("n", "<leader>hcv", "<cmd>CoverageHide<CR>", "Coverage: hide")
map("n", "<leader>ccv", "<cmd>CoverageClear<CR>", "Coverage: clear")

-- ── Folds ─────────────────────────────────────────────────────────────────────
-- Lowercase acts at the cursor, uppercase on everything.
map("n", "<leader>zt", "za", "Fold: toggle at cursor")
map("n", "<leader>zT", "zA", "Fold: toggle recursively at cursor")
map("n", "<leader>zo", "zo", "Fold: open at cursor")
map("n", "<leader>zc", "zc", "Fold: close at cursor")
map("n", "<leader>zO", "zR", "Fold: open all")
map("n", "<leader>zC", "zM", "Fold: close all")
