require("blink.cmp").setup({
	enabled = function() return not vim.b.large_file end,
	keymap = {
		preset = "none",
		["<C-p>"] = { "select_prev", "fallback" },
		["<C-n>"] = { "select_next", "fallback" },
		["<C-b>"] = { "scroll_documentation_up", "fallback" },
		["<C-f>"] = { "scroll_documentation_down", "fallback" },
		["<C-Space>"] = { "show", "show_documentation", "hide_documentation" },
		["<C-e>"] = { "cancel", "fallback" },
		["<CR>"] = { "accept", "fallback" },
		["<Tab>"] = { "select_next", "snippet_forward", "fallback" },
		["<S-Tab>"] = { "select_prev", "snippet_backward", "fallback" },
	},
	completion = {
		list = { selection = { auto_insert = false } },
		documentation = { auto_show = true, auto_show_delay_ms = 200 },
		menu = {
			draw = {
				columns = {
					-- Size the menu to its widest row, not to the longest name plus the
					-- longest import path. Undocumented in blink: without it, only the gap returns.
					{ "label", "label_description", gap = 1, overlap_components = true },
					{ "kind_icon", "kind", gap = 1 },
					{ "source_name" },
				},
				components = {
					source_name = {
						text = function(ctx)
							local name = ctx.source_name == "Snippets" and "Snippet" or ctx.source_name
							return "[" .. name .. "]"
						end,
					},
				},
			},
		},
	},
	-- Our own snippets are in snippets/, which blink reads by default.
	sources = { default = { "lsp", "snippets", "buffer", "path" } },
	cmdline = { enabled = false },
})
