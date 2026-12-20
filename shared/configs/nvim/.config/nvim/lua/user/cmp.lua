local source_labels = {
	LSP      = "[LSP]",
	Snippets = "[Snippet]",
	Buffer   = "[Buffer]",
	Path     = "[Path]",
}

require("blink.cmp").setup({
	-- Explicit bindings matching the previous nvim-cmp setup.
	keymap = {
		preset = "none",
		["<C-p>"]     = { "select_prev", "fallback" },
		["<C-n>"]     = { "select_next", "fallback" },
		["<C-b>"]     = { "scroll_documentation_up", "fallback" },
		["<C-f>"]     = { "scroll_documentation_down", "fallback" },
		["<C-Space>"] = { "show", "show_documentation", "hide_documentation" },
		["<C-y>"]     = false,
		["<C-e>"]     = { "cancel", "fallback" },
		["<CR>"]      = { "accept", "fallback" },
		["<Tab>"]     = { "select_next", "snippet_forward", "fallback" },
		["<S-Tab>"]   = { "select_prev", "snippet_backward", "fallback" },
	},

	appearance = {
		nerd_font_variant = "mono",
	},

	completion = {
		accept = {
			auto_brackets = { enabled = true },
		},
		list = {
			selection = {
				preselect = true,
				auto_insert = false,
			},
		},
		menu = {
			-- No explicit border: inherits vim.o.winborder ("rounded", options.lua).
			draw = {
				columns = {
					{ "label", "label_description", gap = 1 },
					{ "kind_icon", "kind", gap = 1 },
					{ "source_name" },
				},
				components = {
					source_name = {
						text = function(ctx)
							return source_labels[ctx.source_name] or ("[" .. ctx.source_name .. "]")
						end,
					},
				},
			},
		},
		documentation = {
			auto_show = true,
			auto_show_delay_ms = 200,
		},
		ghost_text = {
			enabled = false,
		},
	},

	sources = {
		default = { "lsp", "snippets", "buffer", "path" },
		providers = {
			snippets = {
				opts = {
					friendly_snippets = true,
					search_paths = { vim.fn.stdpath("config") .. "/snippets" },
				},
			},
		},
	},

	-- Match previous setup: no cmdline completion popup.
	cmdline = {
		enabled = false,
	},

	fuzzy = {
		implementation = "prefer_rust_with_warning",
	},
})
