-- Globals that must exist before any plugin loads.

-- No plugin here uses a Python, Perl, Ruby or Node provider; skip looking for them.
vim.g.loaded_python3_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_node_provider = 0

vim.g.mapleader = "\\"
vim.g.maplocalleader = "\\"

-- nvim-tree replaces the built-in file browser.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
