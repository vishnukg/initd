# Mise primer

Mise (pronounced "meez") is a polyglot runtime and tool version manager. It
replaces `nvm`, `rbenv`, `pyenv`, `tfenv`, and similar single-language tools
with one binary that handles all of them. It also manages CLI tools and LSP
servers — anything that needs a pinned version.

This repo's tool inventory and bootstrap configuration live in `shared/configs/mise/.config/mise/`, symlinked to `~/.config/mise` by `ensure_mise_config_link` in `shared/lib/bootstrap.sh`.

## How mise manages versions

Mise stores each tool version in its own directory under
`~/.local/share/mise/installs/<tool>/<version>/`. Multiple versions can be
installed simultaneously; mise decides which one to activate based on the
nearest `mise.toml` / `.tool-versions` file, falling back to the global config.

```
~/.local/share/mise/installs/
  node/
    24.15.0/bin/node
  python/
    3.14.5/bin/python3
  go/
    1.26.3/bin/go
```

## Shims vs activate

There are two ways mise can intercept a command like `node`:

**`mise activate`** — hooks into the shell's `cd` and prompt cycle to prepend
the right version's `bin/` directory onto `$PATH` dynamically. Fast for
interactive use but requires mise to run code on every directory change. Because
it manipulates `$PATH` at runtime, tools launched outside the shell (editors,
daemons, GUI apps) may start with a stale or partial PATH if they don't go
through the shell's eval hook.

**Shims** — mise creates thin wrapper scripts in a single fixed directory
(`~/.local/share/mise/shims/`). Every managed tool gets one:

```
~/.local/share/mise/shims/
  node      ← thin wrapper
  python3   ← thin wrapper
  go        ← thin wrapper
  gopls     ← thin wrapper
  stylua    ← thin wrapper
  ...
```

When you run `node`, the shim runs first. It asks mise which version is active
for the current directory, then exec's the real binary from
`~/.local/share/mise/installs/node/<version>/bin/node`. The lookup adds a few
milliseconds but the shim directory never changes, so any process that has it
on `$PATH` — the shell, nvim, CI, a launchd daemon — always gets the right
version without needing mise to be "activated" at all.

This repo uses **both**, each where it is strongest:

- **Shims are the baseline.** `~/.config/fish/config.fish` adds the shim
  directory at shell startup, for every shell:

  ```fish
  fish_add_path ~/.local/share/mise/shims
  ```

  Anything that inherits PATH without going through an interactive prompt —
  scripts, nvim's `vim.fn.executable()` lookups for LSPs/formatters, CI,
  launchd — resolves tools through shims and always gets the right version.

- **Interactive shells additionally run `mise activate`.** The interactive
  section of `config.fish` generates fresh initialization from the selected
  binary, like zoxide and starship, without a shared cache:

  ```fish
  set -g mise_fish_mode disable_arrow
  __initd_tool_init mise activate fish
  __initd_tool_init zoxide init fish
  __initd_tool_init starship init fish --print-full-init
  ```

  That registers a prompt hook which prepends the *real* tool `bin/`
  directories to PATH, ahead of the shims. Interactive launches therefore
  exec the actual binary directly.

  It runs at startup, before the zoxide and starship inits, so those two run
  the real binaries. It used to be deferred to the first command, which kept
  activation's `mise hook-env` (~24 ms on the Mac, ~44 ms on the dev box) off
  the first prompt, but then each init went through a shim: ~25 ms apiece on
  the Mac and ~45-55 ms on the dev box against 1-4 ms direct. Measured on the
  Mac on 2026-11-20, from a shims-only PATH like a new tmux pane's: startup
  59 → 50 ms, and startup plus the first command 93 → 48 ms.

  It also sets `mise_fish_mode disable_arrow` before sourcing. mise's script
  otherwise installs a PWD hook that re-evaluates the toolset on every `cd`
  and then again at the next prompt; the prompt hook alone suffices, since
  fish_prompt handlers run before the prompt is drawn. cd + prompt is ~30 ms
  on 54 tools, ~23 ms of it the `hook-env` run: mise does a full
  re-evaluation on every directory change (it schedules its enter/leave hooks
  there), so `hook_env.cache_ttl` and `hook_env.chpwd_only` cannot skip it —
  both measure the same ~23 ms. A prompt in the same directory takes the
  early-exit path at ~7 ms.

  **Tried and dropped (2026-12-30): skipping that run outside projects.** Wrapping
  mise's `__mise_env_eval` took `cd` from 45 to 13 ms on the Linux laptop on
  battery, but it relied on an internal function name and on our own list of
  the files mise reads; a file missing from that list would mean a wrong tool
  version with no warning. mise runs it on purpose
  ([#15293](https://github.com/jdx/mise/issues/15293)). Commit `6b313e3` has it.

`config.fish` deliberately does **not** put any `~/.local/share/mise/installs/…`
directory on PATH itself. It used to add starship's and zoxide's so the prompt
would skip the shim, but mise's `hook-env` treats install dirs it finds in the
inherited PATH as already covered: it leaves them out of the tool list it
prepends and moves them to the very end of PATH, behind the shims. The result
was the opposite of the intent — in every activated shell `zoxide` resolved to
the shim, so its PWD hook cost ~26 ms per `cd` instead of ~2.5 ms (measured
2026-09-04). Left to mise, both dirs land at the front of PATH on activation.
starship never needed the entry: its init embeds the absolute binary
path, so the prompt does not consult PATH at all.

## Why the hybrid

Shims alone have two interactive costs. Every launch pays the lookup: the shim
*is* the `mise` binary, which resolves the version and then `exec`s the real
tool — ~25ms added to every `nvim`, `rg`, `node`. And because the foreground
process is briefly named `mise`, tmux's `#{pane_current_command}` samples that
name and shows `mise` in the tab until the next redraw trigger.

Activate alone breaks non-interactive contexts: PATH is injected by a prompt
hook, so editors, daemons, and scripts that never render a prompt would start
with no mise tools at all.

The hybrid costs and gains:

- **Per interactive shell:** generate mise activation, then Starship/zoxide
  init, at startup. Fresh generation avoids cache races,
  stale binary references after upgrades, and captured PATH from other shells.
- **Per prompt:** one `mise hook-env` call — ~7 ms when the directory and
  config files are unchanged (early exit), ~23 ms after a `cd`. This replaces
  the ~25ms previously paid on *every tool launch*.
- **Non-interactive contexts** are unchanged: shims stay on PATH as the
  fallback and keep working everywhere.

## Configuration

`shared/configs/mise/.config/mise/` holds both the global runtime/tool inventory
and the layered `mise bootstrap` / `mise dotfiles` configuration for all three
platforms:

| File | What it contains |
|---|---|
| `miserc.toml` | `auto_env = false` and `[env_sets]` (`macos-personal`, `macos-work`, `linux-personal`, `vm-personal`, `vm-lima`); `--save-env` writes the chosen set into the gitignored `miserc.local.toml` |
| `config.toml` | `[settings]`, `[env]`, `[vars]` (`initd_root`, `git_email`), `[tools]` (runtimes, LSPs, CLI tools, linters/formatters), universal CLI `[dotfiles]`, and shared `[bootstrap.hooks]` |
| `config.desktop.toml` | Cross-platform desktop `[dotfiles]` (kitty) and the private font sync hook |
| `config.personal.toml` | Personal `vars.git_email` |
| `config.agents.toml` | Claude Code, Codex, Antigravity and status hooks for personal Macs, Linux and Ubuntu guests (a work Mac gets only Claude Code, from `config.work.toml`) |
| `config.lima.toml` | Lima guest settings for public downloads without GitHub login or SSH key registration. `vm/bootstrap.sh` picks `vm-lima` when `INITD_LIMA=1` is set or `~/.config/initd-lima` exists |
| `config.desktop-personal.toml` | Personal `[dotfile_groups.personal]` (`~/.ssh/config`, `~/.ssh/dev-box.sh`) and `ssh-keys` hook |
| `config.work.toml` | Prompted `vars.git_email` (empty default) and `skip = true` override for MDM-managed `google-chrome` on work Macs |
| `config.macos.toml` | Xcode CLT, keyboard defaults, Homebrew formulae/casks, Colima LaunchAgent (`dev.mise.colima`), Fish login shell, macOS dotfiles, and `macos/hooks.sh` hooks |
| `config.macos-personal.toml` | Personal macOS dotfile group: 1Password commit signing (`~/.config/git/signing.gitconfig`) and Ghostty (`~/.config/ghostty`), plus Ghostty, Lima, its LaunchAgents (`dev.mise.lima-dev`, `dev.mise.lima-sandbox`) and the personal kitty launcher |
| `config.linux.toml` | Fedora COPRs, third-party RPM repos, dnf packages, `/etc` drop-ins with `on_change` reloads, `docker.socket`, Fish login shell, Linux desktop `[dotfiles]`, and `linux/hooks.sh` hooks |
| `config.vm.toml` | Ubuntu apt config, Fish 4 PPA, `github-cli` deb822 source, headless CLI apt packages, unattended security updates + timers, Fish login shell, and `vm/hooks.sh` hooks |

Claude Code is installed as `claude-code` from the mise registry
(`aqua:anthropics/claude-code`), which downloads the platform-native binary
directly. Don't switch it to `npm:@anthropic-ai/claude-code`: that package
ships a stub and relies on an npm postinstall script (which mise doesn't run)
to swap in the native binary, leaving a broken `claude` after every upgrade.

Version strings follow mise's resolution rules:

| Value | Meaning |
|---|---|
| `"latest"` | Track the latest stable release; mise updates on `mise upgrade` |
| `"lts"` | Latest LTS release (`node`, `dotnet`) |
| `"3.14"` | Latest patch in the 3.14.x series |
| `"1.22.22"` | Exact pin, never moves |

## Common commands

```sh
mise ls                                      # list all installed tools and their active version
mise ls --missing                            # list tools in config that are not yet installed
mise install                                 # install everything in config.toml
mise install node                            # install just node
mise upgrade                                 # upgrade all "latest" tools to their current latest
mise upgrade node                            # upgrade just node
mise which node                              # print the real binary path behind the shim
mise exec -- node -e ""                      # run a command in the mise environment explicitly
mise bootstrap plan                          # preview system package and hook changes
mise bootstrap --dry-run                     # preview full bootstrap run
mise dot apply --prune                       # re-apply dotfiles, prune deselected groups, run post-dotfiles hooks (Linux: may sudo)
mise bootstrap packages use brew:<pkg>       # add a Homebrew formula and install it
mise bootstrap packages prune --dry-run      # check for Homebrew formulae outside the config
mise vars git_email=<email>                  # save machine-local work Git email
```

## Adding a new tool

Add a line to `[tools]` in `shared/configs/mise/.config/mise/config.toml` and run
`mise install`. The shim is created automatically. No PATH changes needed.

```toml
[tools]
"npm:ts-node" = "latest"
```

If the tool also needs to be available to nvim, the shim makes the binary
discoverable. Register an LSP in `lua/user/lsp/servers.lua`, or add its
formatter/linter in `lua/user/conform.lua` / `lua/user/lint.lua`, before Neovim will use it.
