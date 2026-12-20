-- Register LspAttach autocmd BEFORE enabling any servers so no attach event
-- fires before our keymaps and inlay hints are wired up.
require("user.lsp.handlers").setup()
require("user.lsp.servers")
