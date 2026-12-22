require("nvim-autopairs").setup({
	check_ts = true, -- no pairs inside strings, using treesitter
	disable_filetype = { "fzf", "grug-far" },
	fast_wrap = { highlight = "PmenuSel", highlight_grey = "LineNr" }, -- <M-e>
})
