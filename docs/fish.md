# Fish shell primer

Fish is the default shell for this repo. It is fast, has autosuggestions and
syntax highlighting built in, and requires almost no configuration to feel good.

## Key differences from zsh/bash

Fish is not POSIX-compatible. Shell scripts with a `#!/bin/bash` shebang still
run fine — the incompatibility only matters when writing fish config or sourcing
bash scripts directly into fish.

| Concept | bash/zsh | fish |
|---|---|---|
| Set variable | `export FOO=bar` | `set -gx FOO bar` |
| Condition | `if [ -f file ]` | `if test -f file` |
| Check command exists | `command -v foo` | `command -q foo` |
| String interpolation | `"hello $name"` | `"hello $name"` (same) |
| Source a file | `source file` | `source file` |
| Capture output | `$(cmd)` | `$(cmd)` or `(cmd)` |
| Function | `foo() { ... }` | `function foo; ...; end` |
| Pipe to eval | `eval "$(cmd)"` | `cmd \| source` |

## Variables

```fish
set -l name "value"        # explicitly local to the current scope
set -g name "value"        # global (current session, gone when fish exits)
set -gx name "value"       # global + exported to child processes
set -U name "value"        # universal (persists across all sessions forever)
```

### Global vs universal — when each makes sense

**Global (`-g`)** controls scope, not export. Use `-gx` when child processes
such as Neovim need the value. `fish_add_path -g` avoids universal-variable
writes, but preserves existing `fish_user_paths` entries and their order;
it does not remove old paths simply because they disappear from the config.

```fish
set -gx PATH /opt/homebrew/bin $PATH   # equivalent to bash's: export PATH=...
```

**Universal (`-U`)** variables are stored permanently in `fish_variables` and
survive across sessions without `config.fish` needing to run. Useful for
preferences you want to set once (e.g. `set -U fish_greeting ""`), but
unnecessary for PATH — since `config.fish` always runs at session start anyway.

## Neovim subprocess PATH

Neovim, conform.nvim, and nvim-lint inherit their environment from the shell that launches
them; the Neovim config does not rewrite `vim.env.PATH`.

`config.fish` establishes the portable PATH before its interactive-shell early
return:

```fish
# Apple Silicon only, when Homebrew exists
fish_add_path /opt/homebrew/bin /opt/homebrew/sbin

# Every platform and shell context
fish_add_path ~/.local/share/mise/shims
```

That means interactive shells, `fish -c`, Neovim, and commands spawned by
conform.nvim/nvim-lint all see the same mise-managed LSP/formatter binaries. Interactive fish
also uses the cached `mise activate` hook so direct tool directories take
precedence over shims; non-interactive contexts retain the stable shim fallback.
There is no `/etc/paths` modification or Neovim-specific PATH workaround.

### Check for old mise paths

An older `config.fish` saved some mise install directories in the
universal `fish_user_paths`, which outlives the config. They send tools like
`zoxide` through a mise shim and make Fish start more slowly. Check each machine
once, in Fish; no output means there is nothing to fix:

```fish
set -eg fish_user_paths   # look past this session's copy at the saved one
string match -- '*/mise/installs/*' $fish_user_paths
```

If it prints something, remove those entries in the same shell, then open a new
one:

```fish
set -U fish_user_paths (string match -v -- '*/mise/installs/*' $fish_user_paths)
```

`set -U | grep` is not a reliable check: `set` shortens long values. The personal
Mac was clean on 2026-12-29.

## Abbreviations vs aliases

Fish has both. Prefer `abbr` for commands you type interactively — they expand
in the command line so you always see the full command before it runs.

```fish
abbr -a gst 'git status'   # expands when you press space or enter
alias vi nvim               # substitutes silently, like a regular alias
```

## Functions

Functions live in `~/.config/fish/functions/<name>.fish` and are autoloaded on
first call — no need to source them.

```fish
# ~/.config/fish/functions/mkcd.fish
function mkcd
    mkdir -p $argv && cd $argv
end
```

## Plugins (fisher)

Plugins are managed with [fisher](https://github.com/jorgebucaran/fisher).
Installed plugins are tracked in `fish_plugins` which is committed to this repo,
so `fisher update` on a new machine restores everything.

```fish
fisher install owner/repo   # install
fisher update               # sync all plugins from fish_plugins
fisher remove owner/repo    # uninstall
```

Current plugin: `patrickf1/fzf.fish`.

## Useful built-in shortcuts

| Key | Action |
|---|---|
| `→` (right arrow) | Accept the grey autosuggestion |
| `Alt+.` | Insert last argument from previous command |
| `Alt+↑` | Search history for commands starting with current input |
| `Ctrl+R` | Fuzzy history search (via fzf.fish) |
| `Ctrl+Alt+F` | Fuzzy file/directory search (via fzf.fish) |
| `Ctrl+Alt+L` | Fuzzy git log search (via fzf.fish) |
| `Ctrl+Alt+S` | Fuzzy git status search (via fzf.fish) |
| `Esc` | Switch to normal (vi) mode |
| `Ctrl+A` / `Ctrl+E` | Beginning / end of line (restored in insert mode) |

## Config layout

```
fish/.config/fish/
  config.fish          # main config — runs for every fish invocation (see below)
  fish_plugins         # fisher plugin list — committed to git
  fish_variables       # universal variables — NOT committed (machine-local state)
  conf.d/              # auto-sourced snippets (gitignored; managed by fisher)
  functions/           # autoloaded functions (gitignored; managed by fisher)
  themes/              # .theme files (if any custom themes are added)
```

## Interactive vs non-interactive

`config.fish` runs for **every** fish invocation — not just terminal sessions. That
includes scripts (`fish myscript.fish`), inline commands (`fish -c "..."`), and
subshells spawned by editors or tools. Fish calls these **non-interactive** contexts.

Config split in `config.fish`:

```
┌─ always runs ───────────────────────────────────────────┐
│  Homebrew PATH + env vars   (scripts need these)        │
│  fish_add_path              (PATH additions, idempotent) │
│  mise shims                 (tool versions for scripts)  │
└─────────────────────────────────────────────────────────┘
  if not status is-interactive; return; end
┌─ interactive only ──────────────────────────────────────┐
│  Theme, vi mode, key bindings                           │
│  Aliases and abbreviations                              │
│  zoxide, starship                                       │
└─────────────────────────────────────────────────────────┘
```

Without this guard, every `fish -c "git status"` from Neovim would wastefully
load all 37 git abbreviations, run `starship init`, `zoxide init`, and set vi key
bindings — none of which have any effect outside a terminal.

The same rule applies to `conf.d/` files that define interactive-only behaviour.
`conf.d/fzf.fish` already does this with its own guard at the top.

## Startup speed choices

The config keeps startup fast by avoiding setup commands during shell startup:

- mise shims provide PATH in every shell; interactive shells activate mise at
  startup, which keeps real tool binaries ahead of the shims.
- Starship and zoxide initialize from the currently selected binaries each
  interactive startup. There is no shared init cache, shim-mtime invalidation,
  or cached PATH. Failed initialization output is not sourced. This trades
  some startup work for simpler, upgrade-safe behavior.
- Nord colors are set directly with `fish_color_*` variables instead of running
  `fish_config theme choose nord` on every shell start.
- `fish_greeting` is a normal global variable, not a universal variable written
  back to `fish_variables`.
- Fisher plugins are kept minimal. Fish already has history autosuggestions
  built in, so only `fzf.fish` is installed.

## Machine-local config

Use two gitignored files for machine-specific settings:

```
~/.config/fish/local.env.fish  # environment: every shell, including fish -c
~/.config/fish/local.fish      # aliases and preferences: interactive only
```

Both are optional and resolved relative to Fish's actual config directory
(`$__fish_config_dir`, including `XDG_CONFIG_HOME` overrides). For example:

```fish
# ~/.config/fish/local.env.fish  (not in git)
set -gx GOPRIVATE "github.com/mycompany/*"
set -gx WORK_API_KEY "..."
set -gx INITD_TMUX_AUTO_ATTACH 0  # optional: disable automatic tmux attachment

# ~/.config/fish/local.fish  (not in git)
abbr -a deploy './scripts/deploy.sh staging'
```

Move environment exports from an existing `local.fish` into `local.env.fish`
if scripts need them. Existing personal overrides are not moved automatically.
Keep environment setup quiet and idempotent because every Fish invocation loads it.
