# AGENTS.md

Guidance for any coding agent working in this repository. `CLAUDE.md` is a link to this file, for Claude Code: edit this one.

## On the work Mac: read-only checkout

This is the work Mac if `~/.config/mise/miserc.local.toml` says `macos-work`. There,
never edit tracked files, commit or push: shared changes are made on a personal
machine and pulled.

Packages only work needs go in `~/.config/mise/config.work.local.toml`. It is
gitignored, loads only on the work profile, and `sup` keeps its packages updated.
Always pass the file with `-p`, or mise can write to a tracked config instead:

```bash
work=~/.config/mise/config.work.local.toml
mise bootstrap packages use -p "$work" brew:<formula>      # or brew-cask:<app>
mise use -p "$work" <tool>                                 # CLI tools and runtimes
git -C ~/.config/initd status --short                      # expect no output
```

- Prefer mise's own tools (`mise registry <tool>`) over brew for CLI tools.
- Keep what is already in the file: it can hold workarounds for the work registry.
- To leave a shared app unmanaged there, add
  `"brew-cask:<app>" = { skip = true }` under `[bootstrap.packages]`.
- Removing a line does not uninstall the package; do that separately.

## Commands

```bash
# Full regression suite (includes isolated tmux servers and Linux helper mocks).
# The glob is QUOTED so node expands it recursively: an unquoted tests/*.test.mjs
# matches nothing now that the suite is split by platform, and `node --test` with
# no matching file reports "tests 0" and exits 0 - a green run that ran nothing.
INITD_TEST_TMUX=1 node --test 'tests/**/*.test.mjs'

# Run platform + shared tests (auto-detects macos or linux)
./test.sh

# Agent status: process/session isolation, model switches, concurrent writes, and
# agent-state.sh (tab dots, agent counts, C-a a / C-a g) on isolated tmux servers
INITD_TEST_TMUX=1 node --test tests/shared/agent-*.test.mjs tests/shared/status-publisher.test.mjs tests/shared/watcher-lifecycle.test.mjs tests/shared/enterprise-quota.test.mjs

# Config files bootstrap merges into rather than owns (~/.claude/settings.json,
# ~/.gemini/antigravity-cli/settings.json, ~/.docker/config.json) plus the Firefox profile glue
node --test tests/shared/bootstrap-config.test.mjs

# Fish startup (isolated configuration and mock tools; requires fish and node)
node --test tests/shared/fish-config.test.mjs
# Also test concurrent tmux attachment using a separate temporary server
INITD_TEST_TMUX=1 node --test tests/shared/fish-config.test.mjs

# Syntax-check every script. One `bash -n` call per file, not
# `bash -n file1 file2 ...` - bash -n only ever checks its FIRST argument;
# every filename after that becomes a positional parameter ($1, $2, ...) to
# that first script, never opened at all, so a multi-arg call silently
# "passes" without checking anything past the first file.
for f in bootstrap.sh update.sh test.sh \
  shared/lib/bootstrap.sh \
  shared/configs/tmux/.config/tmux/agent-state.sh \
  shared/configs/tmux/.config/tmux/names.sh \
  shared/configs/kitty/.config/kitty/start-tmux.sh \
  shared/configs/ssh/.ssh/dev-box.sh \
  macos/bootstrap.sh macos/hooks.sh \
  linux/bootstrap.sh linux/hooks.sh linux/scripts/*.sh \
  linux/configs/networkmanager/90-initd-wifi-powersave \
  linux/configs/networkmanager/90-initd-wifi-bgscan \
  vm/bootstrap.sh vm/hooks.sh; do
  bash -n "$f" && echo "OK   $f" || echo "FAIL $f"
done

# Syntax-check every Node script.
for f in shared/configs/tmux/.config/tmux/*.mjs shared/lib/*.mjs \
  tests/*/*.test.mjs linux/setup-apps.mjs linux/scripts/*.mjs linux/configs/quickshell/*.mjs \
  macos/*.mjs; do
  node --check "$f" && echo "OK   $f" || echo "FAIL $f"
done

# Full bootstrap. The platform is detected (macOS → macos, Fedora → linux,
# Ubuntu → vm); naming it (bootstrap.sh vm) also works.
bash bootstrap.sh [personal|work]         # the profile is macOS only

# Re-apply managed dotfiles (all platforms). Also runs the post-dotfiles hooks:
# on Linux that is all of `linux/hooks.sh post-dotfiles` (downloads, wallpapers,
# daemons, firewall), so it can ask for sudo.
mise dot apply --prune

# Preview bootstrap plan / dry-run
mise bootstrap plan
mise bootstrap --dry-run

# Sync licensed fonts or 1Password SSH public keys standalone
shared/lib/bootstrap.sh fonts
shared/lib/bootstrap.sh ssh-keys

# Switch macOS profile or set the work Mac Git email
bash bootstrap.sh personal                      # or: work
mise vars git_email=<email> && mise dot apply   # set work email directly

# macOS — add a Homebrew formula/cask to mise bootstrap packages and install it
mise bootstrap packages use brew:<package>
mise bootstrap packages use brew-cask:<package>
mise bootstrap packages prune --dry-run

# Desktop shell (Linux): restart the bar or switch the wallpaper
systemctl --user restart initd-quickshell
node ~/.config/wallpaper.mjs pick          # or: next, set <image>, rotation on|off

# Update this machine (platform detected, as above); `sup` in Fish does the same
bash update.sh
```

## Architecture

Runtime code lives in four intentionally decoupled directories: `shared/`, `macos/`, `linux/`, and `vm/`. Tests live in the root `tests/` directory; see `docs/testing.md` for test organization and Arrange/Act/Assert conventions. The contract: `shared/` must not branch on OS; if it would need to, push that branch into the platform script.

```
initd/
├── bootstrap.sh              # dispatcher: detects the platform (or takes its name) → <platform>/bootstrap.sh
├── update.sh                 # updater: bootstrap.sh --update
├── test.sh                   # runs platform + shared tests (or `test.sh all`)
├── tests/                    # behavior tests and isolated integration tests
├── docs/                     # configuration guides and testing conventions
├── shared/                   # cross-platform — sourced by all bootstraps
│   ├── lib/                  # bootstrap.sh (logging, unified mise bootstrap/update runner, shared hooks:
│   │                         #   gh-auth, fonts, ssh-keys, agent-statuslines, dotnet-prune, fisher),
│   │                         #   agent-statuslines.mjs, json-file.mjs, dotnet-prune.mjs
│   ├── configs/              # colima, fish, git, kitty, mise (miserc.toml + config.<env>.toml),
│   │                         #   nvim, starship, tmux
│   └── fonts/                # gitignored clone of the PRIVATE vishnukg/fonts repo (Berkeley Mono)
├── macos/                    # self-contained — `rm -rf macos/` and Linux still works
│   ├── bootstrap.sh          # thin wrapper around `mise bootstrap` (platform guard, PATH prep, package prune check)
│   ├── hooks.sh              # macOS-only hooks invoked by config.macos.toml (1Password socket, fonts copy, docker-config, terminfo, Claude prescan)
│   ├── docker-config.mjs     # credsStore + brew cli-plugins dir → ~/.docker/config.json
│   └── configs/              # personal only: git (1Password SSH commit signing), ghostty (the dev box terminal)
├── linux/                    # self-contained — `rm -rf linux/` and macOS still works
│   ├── bootstrap.sh          # thin wrapper around `mise bootstrap` (Fedora guard, full dnf upgrade/autoremove + firmware on --update)
│   ├── hooks.sh              # Fedora/Hyprland hooks invoked by config.linux.toml (RPM Fusion/codecs, hyprmoncfg, groups, i2c, fonts, wallpapers, daemons, firewall, user units, gsettings, firmware)
│   ├── setup-apps.mjs        # Firefox profile/zoom, Brave launcher/profile
│   ├── scripts/              # live session scripts invoked by Hyprland/Quickshell
│   └── configs/              # hypr, hyprmoncfg, quickshell, rofi, dunst, fontconfig,
│                             #   systemd, gtk-3.0, gtk-4.0, firefox, brave, /etc drop-ins
└── vm/                       # self-contained headless dev box (Ubuntu 24.04+, apt) — no desktop
    ├── bootstrap.sh          # thin wrapper around `mise bootstrap` (Ubuntu guard, full apt update/upgrade/autoremove on --update)
    └── hooks.sh              # Ubuntu VM hooks invoked by config.vm.toml (CA trust store guard, conditional Docker, GitHub SSH key, upstream tmux-builds)
```

### Execution flow

```
bootstrap.sh [macos|linux|vm] [personal|work]  # not named: Darwin → macos; /etc/os-release fedora → linux, ubuntu → vm
  └─ exec <platform>/bootstrap.sh             # which refuses the wrong OS before installing anything
update.sh [macos|linux|vm]                    # same, with --update

<platform>/bootstrap.sh [personal|work | --update]  (dispatched via shared/lib/bootstrap.sh)
  ├─ ensure_user_context, ensure_supported_platform, [prepare_platform_env]
  ├─ ensure_mise_local                        # mise.run into ~/.local/bin if missing or too old
  ├─ ensure_mise_config_link                  # ~/.config/mise → shared/configs/mise/.config/mise + mise trust
  ├─ resolve_env_set                          # macos-personal|macos-work on macOS; linux-personal on Linux; vm-personal, or vm-lima in a Lima VM (saved to miserc.local.toml)
  ├─ [pre_update_platform]                    # vm --update: apt-get update
  ├─ mise [-E <env_set>] bootstrap [--self-update] --upgrade --force-dotfiles --prune-dotfiles [--prompt-vars --save-env] --yes --raw
  │    ├─ macos (config.macos*.toml):
  │    │    ├─ [bootstrap.macos]              # headless Xcode Command Line Tools
  │    │    ├─ [bootstrap.packages]           # Homebrew formulae + casks (config.work.toml skips google-chrome)
  │    │    ├─ post-packages hooks            # shared/lib/bootstrap.sh gh-auth, fonts
  │    │    ├─ [dotfiles] & [dotfile_groups]  # CLI + desktop + Colima template + ~/.hushlogin + rendered local.gitconfig + personal groups
  │    │    ├─ post-dotfiles hooks            # macos/hooks.sh 1password-agent, local-fonts; shared/lib/bootstrap.sh ssh-keys (personal)
  │    │    ├─ [bootstrap.settings.macos.keyboard] & [bootstrap.macos.launchd.agents] (dev.mise.colima; personal: dev.mise.lima-dev, lima-sandbox)
  │    │    ├─ [bootstrap.user]               # login_shell = /opt/homebrew/bin/fish
  │    │    ├─ [tools]                        # mise install + mise upgrade
  │    │    └─ post-tools hooks               # agent-statuslines, dotnet-prune, fisher, docker-config, tmux-terminfo, prescan-claude
  │    ├─ linux (config.linux.toml):
  │    │    ├─ pre-packages files & hooks     # 90-initd.conf, docker/gh/1password/brave repos; linux/hooks.sh pre-packages (docker conflicts, RPM Fusion + Intel driver)
  │    │    ├─ [bootstrap.dnf.repos] & [bootstrap.packages]  # hyprland COPR + all dnf packages + @c-development
  │    │    ├─ post-packages hooks            # gh-auth, linux/hooks.sh post-packages (hyprmoncfg rpm, docker/video groups, i2c), fonts
  │    │    ├─ [bootstrap.files] & [bootstrap.services]      # /etc drop-ins (ZRAM, sysctl/BBR, journald, logind, udev, NM, dracut) + reloads; docker.socket
  │    │    ├─ [dotfiles] & [dotfile_groups]  # CLI + desktop + all 25 Linux configs/units/scripts + personal groups
  │    │    ├─ post-dotfiles hooks            # linux/hooks.sh post-dotfiles (fonts, wallpapers, Nerd Fonts, MoreWaita, daemons, firewall, user units, gsettings, blueman), ssh-keys (personal)
  │    │    ├─ [bootstrap.user]               # login_shell = /usr/bin/fish
  │    │    ├─ [tools]                        # mise install + mise upgrade
  │    │    └─ post-tools hooks               # agent-statuslines, dotnet-prune, fisher, linux/hooks.sh post-tools (wallpaper ensure, setup-apps.mjs all)
  │    └─ vm (config.vm.toml):
  │         ├─ pre-packages files & hooks     # 90-initd.conf; vm/hooks.sh pre-packages (ca-certificates upgrade + compromised root guard)
  │         ├─ [bootstrap.apt.sources] & [bootstrap.packages] # fish-shell/release-4 PPA, github-cli deb822 source, CLI apt packages + build deps
  │         ├─ post-packages hooks            # gh-auth, vm/hooks.sh docker, github-ssh, tmux (upstream tmux-builds → ~/.local/bin)
  │         ├─ [bootstrap.files] & [bootstrap.services]      # zz-initd-security-updates + unmasked apt-daily*/unattended-upgrades
  │         ├─ [dotfiles]                     # universal CLI dotfiles + rendered local.gitconfig ONLY (zero desktop/personal-desktop links)
  │         ├─ [bootstrap.user]               # login_shell = /usr/bin/fish
  │         ├─ [tools]                        # mise install + mise upgrade
  │         └─ post-tools hooks               # agent-statuslines, dotnet-prune, fisher
  └─ [post_update_platform]                   # macos: packages prune --dry-run; linux: dnf upgrade/autoremove + firmware; vm: apt upgrade/autoremove
```

### Script sourcing

All platform bootstraps and hooks scripts source a single file:

```
shared/lib/bootstrap.sh         ← logging (log_*, require_command), unified mise bootstrap/update runner
                                   (ensure_user_context, ensure_mise_local, ensure_mise_config_link, resolve_env_set,
                                   run_mise_bootstrap, run_mise_update,
                                   dispatch_mise_bootstrap_cli: the one argument parser), and shared hooks (gh-auth, fonts, ssh-keys,
                                   agent-statuslines, dotnet-prune, fisher). Bash 3.2 safe; no OS branching.
```

**`set -e` does nothing inside a function (or subshell) called before `||`, `&&`, or in an `if`.** Every step in such a function needs its own `|| return 1` or `|| exit 1`, which is why `install_tmux` and `install_hyprmoncfg` have them. When these were first merged from standalone scripts, a failed checksum was installed anyway. Test them through the wrapper bootstrap calls (`ensure_tmux`, `ensure_hyprmoncfg`, not `install_tmux` alone): called alone, `set -e` works and hides the bug.

### Managed dotfiles (`mise dotfiles` across all platforms)

All three platforms use `mise`'s native `[dotfiles]` and `[dotfile_groups]` across the layered configs in `shared/configs/mise/.config/mise/` (`config.toml`, `config.desktop.toml`, `config.personal.toml`, `config.desktop-personal.toml`, `config.work.toml`, `config.macos.toml`, `config.macos-personal.toml`, `config.linux.toml`, `config.vm.toml`, `config.agents.toml`, `config.lima.toml`), selected via `[env_sets]` in `miserc.toml` (`macos-personal`, `macos-work`, `linux-personal`, `vm-personal`, `vm-lima`; persisted to the gitignored `miserc.local.toml` by `--save-env`). Personal-only links (`~/.ssh/config`, `~/.ssh/dev-box.sh`, `~/.config/git/signing.gitconfig`, `~/.config/ghostty`) live in `[dotfile_groups]` so `--prune-dotfiles` removes them cleanly on `macos-work` without touching user-owned files.

Paths that cannot be static `[dotfiles]` entries stay in platform hooks:
- Private Berkeley Mono fonts (`shared/fonts/berkeley-mono` is optional and may not exist yet, and macOS CoreText rejects symlinks): copied by `macos/hooks.sh local-fonts` and linked by `linux/hooks.sh post-dotfiles`.
- `~/.1password/agent.sock` on macOS (dangles until 1Password's SSH agent is enabled): managed by `macos/hooks.sh 1password-agent`.
- Firefox profile files on Linux (profile directory name is dynamic): linked by `linux/setup-apps.mjs`.

`~/.gitconfig` points at the single `shared/configs/git/gitconfig`. That base config carries the name but **no email**, sets `user.useConfigOnly = true`, and `[include]`s `~/.config/git/local.gitconfig` (rendered by `mise` from `shared/configs/git/local.gitconfig.tera` using `vars.git_email`). `config.personal.toml` sets the personal address; `config.work.toml` prompts (`--prompt-vars`) with an empty default so pressing Enter leaves `local.gitconfig` empty and `useConfigOnly` refuses to commit rather than committing as the wrong identity.

**Adding a managed config:**
- Universal CLI (all platforms including VM): add to `[dotfiles]` in `shared/configs/mise/.config/mise/config.toml`, placing the source under `shared/configs/<name>/`.
- Cross-platform desktop (macOS & Linux): add to `config.desktop.toml` (or `config.desktop-personal.toml` for personal-only).
- macOS-only: add to `config.macos.toml` (or `config.macos-personal.toml`) and place the source under `macos/configs/<name>/`.
- Linux-only: add to `config.linux.toml` and place the source under `linux/configs/<name>/`.

Then re-run `./test.sh`.

### Machine-local secrets

These paths are gitignored and never committed:

| Path | Purpose |
|---|---|
| `shared/configs/mise/.config/mise/*.local.toml` | Machine-local mise env selection (`miserc.local.toml`, written by `--save-env`) and per-machine overrides (e.g. `config.work.local.toml`) |
| `~/.config/git/local.gitconfig` | Rendered by `mise` from `vars.git_email` (`$MISE_STATE_DIR/vars.toml`) |
| `shared/configs/fish/.config/fish/local.env.fish` | Machine-specific environment variables, loaded by every Fish shell before tmux auto-attach |
| `shared/configs/fish/.config/fish/local.fish` | Interactive-only aliases and preferences |
| `shared/fonts/` | Clone of the PRIVATE `vishnukg/fonts` repo (Berkeley Mono — paid, per-user licensed; this repo is public, so committing the OTFs would redistribute them). Synced by `shared/lib/bootstrap.sh fonts`, which warns-and-skips without `gh` auth |

All follow the same pattern: used at startup/bootstrap if present, silently skipped if absent.

### Dotfile layout convention

Each managed package lives in a subdirectory that mirrors `$HOME`:

```
shared/configs/fish/.config/fish/    →  symlinked as ~/.config/fish
shared/configs/tmux/.config/tmux/    →  symlinked as ~/.config/tmux
linux/configs/hypr/                  →  symlinked as ~/.config/hypr
linux/configs/quickshell/            →  symlinked as ~/.config/quickshell
```

For shared/ the path inside the package mirrors `$HOME` exactly. For linux/ the configs live directly under `linux/configs/<name>/` (no `.config` prefix) because the source path is already namespaced by platform.

Edit files inside this repo, not through the live symlinks.

### Backup safety

`mise bootstrap --force-dotfiles --prune-dotfiles` backs up any pre-existing unmanaged file under `~/.local/state/mise/dotfiles-backups/` before taking ownership, and only prunes unmodified symlinks deployed by deselected `[dotfile_groups]` (never deleting user-owned files). `ensure_mise_config_link` (in `shared/lib/bootstrap.sh`) and `linux/setup-apps.mjs` back up unmanaged files to `${BACKUP_ROOT}/<relative-path>` before replacing them.

### Plain .mjs, no toolchain

Every Node script here is `.mjs` with no build step, no `package.json`, and no `node_modules` — `node --check` is the whole syntax check and `node --test` the whole test runner. Files are run straight out of the repo through the managed symlinks (`node ~/.config/tmux/tmux.mjs watch`, `#!/usr/bin/env node` on `claude-statusline-hook.mjs`), so editing one is the deploy.

**There is no `python3` anywhere in the bootstrap path, and it should stay that way.** Four steps used to shell out to embedded python heredocs — the two JSON merges (`~/.claude/settings.json`, `~/.docker/config.json`), Firefox's `profiles.ini` parse, and the `content-prefs.sqlite` zoom write — which made python an undeclared runtime dependency of a repo that otherwise needs only bash, node and mise. All four are `.mjs` now: `shared/lib/json-file.mjs` holds the merge-don't-own invariant for the JSON callers, and `linux/setup-apps.mjs` does the INI parse by hand and the sqlite write through `node:sqlite`. Anything new that needs to parse or edit structured data belongs in a tested `.mjs`, not in a heredoc.

All bootstraps and hooks reach Node through **`run_node` (`mise -C "$ROOT_DIR" exec node@lts -- node ...`)** in `shared/lib/bootstrap.sh`, never a bare `node` and never a bare `mise exec -- node`: once `~/.config/mise` is linked, an exec with no tool named installs *every* missing tool in the global config first, which would turn an early helper step into a silent full toolchain install. `node` comes only from mise (`node = "lts"` in `config.toml`; it is never in `[bootstrap.packages]`), so `mise exec node@lts` installs it on demand at any point in bootstrap.

This was briefly TypeScript, run through Node 24's type stripping. It got reverted, and the reasoning is worth keeping so it isn't re-litigated: of the three bugs that actually shipped in `createStatusPublisher`, `tsc` caught exactly one (`pill` used but never imported) and any linter's `no-undef` catches that same one. The two that needed real finding — a missing `set-option` verb, and a doubled cache read whose fallback lacked the try/catch of the call above it — were invisible to it. **The test caught those, and the test is what earned its keep.** Against one linter-grade catch, TypeScript wanted a `node_modules`, a Node ≥22.18 floor, ~30 non-null assertions, and a handful of `x === undefined` guards that are dead at runtime because `Number.isFinite(undefined)` is already false. It also added a silent failure mode this repo did not have: a non-erasable construct (an `enum`, say) throws at load, `main()` swallows it, and the status line just goes blank.

What survived the revert, because it was never really about types: `hookAgent` takes plain `{ pid, parent, names }` rows, and `status-renderer.mjs` formats models and quotas. See `docs/javascript.md` for a reading guide.

If typing ever seems worth revisiting: the bar is a bug class the tests genuinely cannot reach, and JSDoc with `checkJs` gets most of the way there without changing what runs.

### Line endings

`.gitattributes` checks every text file out with LF, whatever the committing machine defaults to: bash and `/etc` configs cannot parse CRLF.

### Linux desktop

Fedora with Hyprland and Quickshell, Wayland only. **Read the component's entry in `docs/linux-desktop.md` before changing anything under `linux/`**: it records why each setting is there and what was already tried and dropped. The rules that are easiest to break:

- **Hyprland's config and every dispatch are Lua**: `hyprctl dispatch 'hl.dsp.focus({ workspace = 2 })'`, not `hyprctl dispatch workspace 2`. Validate with `Hyprland --verify-config --config <path>`.
- **Every `qs ipc` call needs `--any-display`**, or it matches no instance and silently does nothing.
- **Bar logic goes in `linux/configs/quickshell/bar-logic.mjs`**, where tests can reach it. It must also parse in Quickshell's V4 engine, which is narrower than Node (no optional catch binding).
- **Restart Quickshell** (`systemctl --user restart initd-quickshell`) after adding an export to `bar-logic.mjs` or replacing a file rather than writing it in place; live reload misses both.
- **Glyphs are `\u{...}` escapes**: editors and terminals silently drop Private Use Area characters.
- **Nothing on the bar polls what it can read or subscribe to**, and colour there means state, never decoration.
- **Never `firewall-cmd --reload`**: it drops Docker's runtime rules. One change per call.
- **Monitors belong to `hyprmoncfg`**: never set them with `hyprctl keyword monitor`. `hyprmoncfg apply` needs `--confirm-timeout 0` when there is no terminal.
- **Dropping a pref from Firefox's `user.js` doesn't reset it**: delete its line from `prefs.js` with Firefox closed.

### Reference docs

- `docs/bash-primer.md` — repo-specific Bash patterns
- `docs/fish.md` — fish/bash/zsh syntax comparison
- `docs/nvim.md` — Neovim plugin setup and Lazy.nvim usage, and why settings are the way they are
- `docs/terminals.md` — kitty: files, fonts, opacity, speed, and Ghostty as the dev box terminal on the Mac
- `docs/mise.md` — mise tool management
- `docs/colima.md` — Colima (Docker without Docker Desktop) setup and daily use
- `docs/linux-desktop.md` — the Linux desktop, component by component: why each part is the way it is, and what was tried and dropped
- `docs/hyprland.md` — why `hyprland.lua` is the way it is: autostart, Alt+Tab, what it avoids drawing, text and cursor
- `docs/linux-monitors.md` — monitor hotplug/lid switching, manual per-monitor overrides, per-monitor scale, and the register of display shims (the session-target service, the BenQ's fixed monitor rule) with the condition for removing each
- `docs/tmux-sessions.md` — tmux session/window/pane workflow and keybindings
- `docs/remote-dev-box.md` — the exe.dev dev box (`ssh dev`): how it fits together, setting up a new personal machine, rebuilding the VM
