-- after/lsp/emmet_language_server.lua
return {
	filetypes = {
		"css",
		"html",
		"javascriptreact",
		"less",
		"sass",
		"scss",
		"svelte",
		"pug",
		"typescriptreact",
		"vue",
	},
	init_options = {
		syntaxProfiles = {
			html = { filters = "bem" },
		},
	},
}
