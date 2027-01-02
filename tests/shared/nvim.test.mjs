import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const config = fileURLToPath(new URL('../../shared/configs/nvim/.config/nvim', import.meta.url));
const version = spawnSync('nvim', ['--version'], {
    encoding: 'utf8', env: { ...process.env, NVIM_LOG_FILE: os.devNull },
}).stdout;
const skip = !/^NVIM v(?:0\.(?:1[3-9]|[2-9]\d)|[1-9]\d*)\./.test(version) && 'requires Neovim 0.13+';

test('large file guards stay local and edits remove only overlapping lint diagnostics', { skip }, t => {
    // Arrange
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-nvim-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    fs.writeFileSync(path.join(dir, 'large.yaml'), ' '.repeat(512 * 1024 + 1));
    fs.writeFileSync(path.join(dir, 'small.yaml'), 'a:\n  b: 1\nc: 2\n');

    // Act with the real Neovim buffer, LSP config and diagnostic APIs, without downloading plugins.
    const result = spawnSync('nvim', ['--clean', '-i', 'NONE', '--headless', '-l', '-'], {
        cwd: dir, encoding: 'utf8', timeout: 10000,
        env: { ...process.env, HOME: dir, NVIM_LOG_FILE: path.join(dir, 'log'), TEST_CONFIG: config },
        input: `
            vim.opt.rtp:prepend(vim.env.TEST_CONFIG)
            require('user.options')
            vim.lsp.config('yamlls', { root_dir = function(_, cb) cb('project') end })
            vim.lsp.enable = function() end
            require('user.lsp.servers')
            local ns = vim.api.nvim_create_namespace('lint')
            local runs = 0
            package.loaded.lint = {
                linters = { eslint_d = {} },
                get_namespace = function() return ns end,
                try_lint = function() runs = runs + 1 end,
            }
            require('user.lint')
            local root
            local function resolve() vim.lsp.config.yamlls.root_dir(0, function(r) root = r end) end
            vim.cmd.edit('large.yaml')
            resolve()
            assert(vim.b.large_file and not root and runs == 0)
            vim.cmd.edit('small.yaml')
            resolve()
            assert(not vim.b.large_file and root == 'project' and runs == 1)
            vim.diagnostic.set(ns, 0, {
                { lnum = 0, end_lnum = 1, col = 0, message = 'overlaps' },
                { lnum = 2, col = 0, message = 'keep' },
            })
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            vim.api.nvim_exec_autocmds('TextChangedI', {})
            local left = vim.diagnostic.get(0, { namespace = ns })
            assert(#left == 1 and left[1].message == 'keep')
        `,
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
});
