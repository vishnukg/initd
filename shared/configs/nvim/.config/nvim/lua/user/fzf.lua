require("fzf-lua").setup({
	-- Match the Neovim / tmux dark palette (#111116 surface, #4ec994 green
	-- accent, #1c3a2e selection, #bb9af7 match highlights).
	fzf_colors = {
		true,
		["fg"]        = "#9aa5ce",
		["bg"]        = "#111116",
		["hl"]        = "#bb9af7",
		["fg+"]       = "#4ec994",
		["bg+"]       = "#1c3a2e",
		["hl+"]       = "#bb9af7",
		["gutter"]    = "#111116",
		["query"]     = "#dcd7ba",
		["prompt"]    = "#4ec994",
		["pointer"]   = "#4ec994",
		["marker"]    = "#4ec994",
		["info"]      = "#727169",
		["spinner"]   = "#4ec994",
		["header"]    = "#727169",
		["border"]    = "#464d53",
		["separator"] = "#1a1a22",
	},
	fzf_opts = {
		["--pointer"] = "▌",
		["--gutter"]  = " ",
	},
	defaults = {
		prompt = "❯ ",
	},
	buffers = {
		fzf_opts = {
			["--header-lines"] = false,
		},
	},
	keymap = {
		fzf = {
			["ctrl-d"] = "half-page-down",
			["ctrl-n"] = "down",
			["ctrl-p"] = "up",
			["ctrl-u"] = "half-page-up",
		},
	},
	winopts = {
		preview = {
			scrollbar = false,
		},
	},
})
