# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
# Full regression suite (includes isolated tmux servers and Linux helper mocks).
# The glob is QUOTED so node expands it recursively: an unquoted tests/*.test.mjs
# matches nothing now that the suite is split by platform, and `node --test` with
# no matching file reports "tests 0" and exits 0 - a green run that ran nothing.
INITD_TEST_TMUX=1 node --test 'tests/**/*.test.mjs'

# Run install behavior tests (auto-detects host OS; uses temporary home directories)
node --test tests/shared/install.test.mjs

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
  macos/bootstrap.sh \
  linux/bootstrap.sh linux/setup.sh linux/scripts/*.sh \
  vm/bootstrap.sh; do
  bash -n "$f" && echo "OK   $f" || echo "FAIL $f"
done

# Syntax-check every Node script.
for f in shared/configs/tmux/.config/tmux/*.mjs shared/lib/*.mjs \
  tests/*/*.test.mjs linux/setup-apps.mjs linux/scripts/*.mjs linux/configs/quickshell/*.mjs \
  macos/*.mjs; do
  node --check "$f" && echo "OK   $f" || echo "FAIL $f"
done

# Full bootstrap: name the platform, or omit it to detect macos/linux by uname
bash bootstrap.sh macos      # or: linux, vm

# Headless Ubuntu VM (e.g. exe.dev) — must be named; uname alone says "linux"
bash bootstrap.sh vm

# Re-apply managed symlinks only
node shared/lib/link.mjs macos    # or: linux, vm

# Sync licensed fonts or 1Password SSH public keys standalone
shared/lib/bootstrap.sh fonts
shared/lib/bootstrap.sh ssh-keys

# Set the Git identity (both write this machine's email into local.gitconfig)
node shared/lib/git-profile.mjs personal
node shared/lib/git-profile.mjs work

# Preview / run cleanup
node shared/lib/link.mjs <platform> --cleanup --dry-run
node shared/lib/link.mjs <platform> --cleanup

# macOS — add a Homebrew package to the curated Brewfile and install it locally
macos/brewinstall.mjs <package>       # auto-detects formula vs cask
macos/brewinstall.mjs --cask <package>
macos/brewinstall.mjs --formula <package>

# Desktop shell (Linux): restart the bar or switch the wallpaper
systemctl --user restart initd-quickshell
node ~/.config/wallpaper.mjs pick          # or: next, set <image>, rotation on|off

# Update tools (auto-detects macos/linux, or pass platform explicitly)
bash update.sh               # macos or linux
bash update.sh vm            # headless Ubuntu VM
```

## Architecture

Runtime code lives in four intentionally decoupled directories: `shared/`, `macos/`, `linux/`, and `vm/`. Tests live in the root `tests/` directory; see `docs/testing.md` for test organization and Arrange/Act/Assert conventions. The contract: `shared/` must not branch on OS; if it would need to, push that branch into the platform script.

```
initd/
├── bootstrap.sh              # dispatcher: [macos|linux|vm] → <platform>/bootstrap.sh; no arg = uname -s → macos|linux
├── update.sh                 # updater dispatcher: update.sh [macos|linux|vm] → bootstrap.sh --update
├── test.sh                   # runs platform + shared tests (or `test.sh all`)
├── tests/                    # behavior tests and isolated integration tests
├── docs/                     # configuration guides and testing conventions
├── shared/                   # cross-platform — sourced by all bootstraps
│   ├── lib/                  # bootstrap.sh (logging, profile, fonts, ssh-keys, shared helpers),
│   │                         #   link.mjs (install + --cleanup), git-profile.mjs, agent-statuslines.mjs,
│   │                         #   json-file.mjs, dotnet-prune.mjs
│   ├── links.json            # declarative CLI + cross-platform desktop symlink manifest
│   ├── configs/              # colima, fish, git, ghostty, kitty, mise, nvim, starship, tmux
│   └── fonts/                # gitignored clone of the PRIVATE vishnukg/fonts repo (Berkeley Mono)
├── macos/                    # self-contained — `rm -rf macos/` and Linux still works
│   ├── bootstrap.sh          # bootstrap + --update (Homebrew, defaults, Colima, terminfo)
│   ├── Brewfile
│   ├── brewinstall.mjs       # add a formula/cask to Brewfile and install it
│   ├── docker-config.mjs     # credsStore + brew cli-plugins dir → ~/.docker/config.json
│   └── links.json            # macOS-only links (Colima, personal signing)
├── linux/                    # self-contained — `rm -rf linux/` and macOS still works
│   ├── bootstrap.sh          # Fedora Workstation 44+ (dnf5), bootstrap + --update (incl. hyprmoncfg, wallpapers)
│   ├── packages.txt          # dnf package list (one per line) — Wayland/Hyprland stack
│   ├── setup.sh              # system fixes (fonts, /etc drop-ins, gsettings, user units)
│   ├── setup-apps.mjs        # Firefox profile/zoom, Brave launcher/profile, Ghostty launcher
│   ├── links.json            # Linux-only links (Hyprland, Quickshell, systemd, Ghostty, session scripts)
│   ├── scripts/              # live session scripts invoked by Hyprland/Quickshell
│   └── configs/              # hypr, hyprmoncfg, quickshell, rofi, dunst, fontconfig,
│                             #   systemd, gtk-3.0, gtk-4.0, ghostty, firefox, brave, …
└── vm/                       # self-contained headless dev box (Ubuntu 24.04+, apt) — no desktop
    ├── bootstrap.sh          # bootstrap + --update (incl. upstream tmux-builds install)
    ├── packages.txt          # apt list: CLI tools + mise build deps
    └── links.json            # desktop: false — universal CLI links only; retires desktop/Colima links
```

### Execution flow

```
bootstrap.sh [macos|linux|vm]                # refuses a platform that does not match uname -s
  └─ exec macos/bootstrap.sh                  # macos, or no arg on Darwin
  └─ exec linux/bootstrap.sh                  # linux, or no arg on Linux
  └─ exec vm/bootstrap.sh                     # vm only - never picked by uname alone
update.sh [macos|linux|vm]                   # delegates to bootstrap.sh --update

macos/bootstrap.sh
  ├─ ensure_xcode_clt
  ├─ ensure_homebrew
  ├─ prepare_brewfile + brew bundle --no-upgrade
  ├─ ensure_gh_auth                           # before the fonts sync, so a fresh machine gets fonts in one run
  ├─ sync_fonts                               # clone/pull private fonts repo → shared/fonts/
  ├─ setup_git_profile                        # before linking: ~/.ssh/config links on a personal profile only
  ├─ link_managed_configs macos               # shared/lib/link.mjs macos (via mise exec node@lts)
  ├─ ensure_1password_agent_link              # personal only: ~/.1password/agent.sock → the app's Group Container socket (Linux's path); removes initd's link if switching off personal
  ├─ sync_ssh_keys                            # personal only (keys off the ~/.ssh/config link): tightens ~/.ssh to 0700 and copies the exe.dev and GitHub PUBLIC keys out of 1Password's SSH agent
  ├─ ensure_mise_tools                        # mise trust + mise install
  ├─ configure_agent_statuslines              # shared/lib/agent-statuslines.mjs (Claude Code + agy statusLine/hooks)
  ├─ ensure_local_fonts                       # COPIES OTFs → ~/Library/Fonts (macOS won't register symlinked fonts)
  ├─ ensure_tmux_terminfo                     # compiles Homebrew ncurses's tmux-256color into ~/.terminfo
  ├─ ensure_fish (dscl + fisher)
  ├─ apply_macos_defaults
  ├─ ensure_docker_config                     # macos/docker-config.mjs
  ├─ ensure_colima_service                    # brew services start colima
  └─ run_update                               # update_platform 1 (in subshell, non-fatal)

linux/bootstrap.sh
  ├─ ensure_user_context, ensure_fedora
  ├─ queue_listed_packages                     # enables sdegler/hyprland and scottames/ghostty COPRs,
  │                                               queues missing packages.txt entries + @c-development
  ├─ ensure_video_codecs, ensure_gh, ensure_1password, ensure_brave,
  │  queue_docker                             # each adds its repo and QUEUES what is missing
  ├─ install_queued_packages                  # ONE dnf transaction for the whole queue
  ├─ ensure_hyprmoncfg                        # upstream release rpm (inlined install_hyprmoncfg)
  ├─ ensure_docker                            # docker.socket + docker group
  ├─ ensure_mise_local (curl mise.run)
  ├─ ensure_gh_auth                           # before fonts sync
  ├─ sync_fonts                               # clone/pull private fonts repo → shared/fonts/
  ├─ setup_git_profile                        # before linking
  ├─ link_managed_configs linux               # shared/lib/link.mjs linux (incl. session scripts, ghostty-linux.conf, berkeley-mono)
  ├─ sync_wallpapers                          # clone/pull public vishnukg/wallpapers → ~/.local/share/wallpapers
  ├─ sync_ssh_keys                            # personal only
  ├─ ensure_mise_tools                        # mise trust + mise install --yes
  ├─ configure_agent_statuslines              # shared/lib/agent-statuslines.mjs
  ├─ linux/setup.sh                           # fonts, /etc drop-ins, user units, gsettings, linux/setup-apps.mjs
  ├─ ensure_fish (usermod -s + fisher)
  └─ run_update                               # update_platform 1 (dnf + firmware + mise, non-fatal)

vm/bootstrap.sh                               # bash bootstrap.sh vm — never picked by uname alone
  ├─ ensure_user_context, ensure_ubuntu
  ├─ install_packages (vm/packages.txt via apt)
  ├─ ensure_trust_store                       # --only-upgrade ca-certificates + compromised root guard
  ├─ ensure_security_updates                  # unmasks apt timers/unattended-upgrades for security pockets
  ├─ ensure_fish_ppa (fish 4)
  ├─ ensure_docker, ensure_gh, ensure_mise_local
  ├─ ensure_gh_auth                           # before mise install
  ├─ ensure_github_ssh                        # per-box key, verified host key, gh ssh-key add, drops admin:public_key
  ├─ setup_git_profile                        # before linking and before mise install
  ├─ link_managed_configs vm                  # shared/lib/link.mjs vm
  ├─ ensure_mise_tools                        # mise trust + mise install --yes
  ├─ configure_agent_statuslines              # shared/lib/agent-statuslines.mjs
  ├─ ensure_tmux                              # upstream tmux-builds release → ~/.local/bin (inlined install_tmux)
  ├─ ensure_fish (chsh + fisher)
  └─ run_update                               # update_platform 1 (apt + mise, non-fatal)
```

### Script sourcing

All platform bootstraps, `linux/setup.sh`, and standalone Bash helpers source a single file:

```
shared/lib/bootstrap.sh         ← logging (log_*, require_command), profile (initd_profile, initd_os, log_bootstrap_summary),
                                   and OS-agnostic bootstrap/update helpers (run_node, read_package_list, link_managed_configs,
                                   ensure_mise_tools, configure_agent_statuslines, ensure_fish_shell, update_shared_tools,
                                   run_update, dispatch_bootstrap_cli). Bash 3.2 safe; no OS branching.
```

### Managed symlinks (`links.json`)

The ownership list is declared as JSON in two layers, read directly by `shared/lib/link.mjs` (no Bash manifest evaluation):

1. `shared/links.json` defines `"cli"` (universal configs on every machine: Git, fish, mise, Neovim, Starship, tmux) and `"desktop"` (Ghostty, kitty, plus personal-only `~/.ssh/config` and `~/.config/ghostty-dev-box.conf`).
2. `<platform>/links.json` sets `"desktop": true|false` and declares platform-only `"links"`, `"retire"`, and `"retireNonPersonal"` entries:
   - `macos/links.json`: `"desktop": true`, `~/.colima/_templates/default.yaml`, personal-only `~/.config/git/signing.gitconfig`, and `retireNonPersonal` for `~/.1password/agent.sock`. Fonts are deliberately NOT linked on macOS (CoreText refuses symlinked fonts; `ensure_local_fonts` copies them).
   - `linux/links.json`: `"desktop": true`, hypr, hyprmoncfg, quickshell, rofi, dunst, fontconfig, gtk-3.0, gtk-4.0, `~/.config/ghostty-linux.conf`, `~/.gtkrc-2.0`, `~/.icons/default/index.theme`, `whatsapp.desktop`, the systemd user units, all 6 `~/.config/<session-script>` links, conditional `shared/fonts/berkeley-mono` (`ifExists: true`), and retires `~/.colima/_templates/default.yaml`.
   - `vm/links.json`: `"desktop": false` (automatically retires all `"desktop"` links in `shared/links.json`) and retires `~/.colima/_templates/default.yaml`.

`~/.gitconfig` points at the single `shared/configs/git/gitconfig`. That base config carries the name but **no email**, sets `user.useConfigOnly = true`, and `[include]`s `shared/configs/git/local.gitconfig`. Every machine, personal included, gets its email from that file: `shared/lib/git-profile.mjs personal` writes the personal address, `work` prompts for the work one. There is deliberately no fallback — a machine with no `local.gitconfig` refuses to commit (`useConfigOnly`) rather than committing as the wrong identity, and the interactive prompt has no default, so pressing Enter on a work machine picks nothing.

**Adding a managed config:**
- Universal CLI (all platforms including VM): add to `"cli"` in `shared/links.json` and place the source under `shared/configs/<name>/`.
- Cross-platform desktop (macOS & Linux): add to `"desktop"` in `shared/links.json` and place the source under `shared/configs/<name>/`.
- Platform-only: add to `"links"` in `<platform>/links.json` and place the source under `<platform>/configs/<name>/`.

Then re-run `node --test tests/shared/install.test.mjs`.

### Machine-local secrets

These paths are gitignored and never committed:

| Path | Purpose |
|---|---|
| `shared/configs/git/local.gitconfig` | This machine's Git email (personal or work); git refuses to commit without it |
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

`backupPath` in `shared/lib/link.mjs` moves any pre-existing unmanaged file to `${BACKUP_ROOT}/<relative-path>` before taking ownership. `BACKUP_ROOT` is exported by each platform's `bootstrap.sh` so re-applying links uses the same timestamped folder for the whole run.

After linking, `link.mjs` removes any inactive profile-gated or retired symlinks (e.g. personal SSH/dev-box/signing links after switching to `work`, or desktop links on `vm`, only when they still point at initd's source), and `removeStaleLinks` (same file) deletes symlinks that point into this checkout at a path that no longer exists, so dropping an entry from `links.json` and deleting its source needs no one-off migration. It reads only the entries directly inside `~`, `~/.config`, `~/.local/share`, `~/.local/bin` and the directory of each current link, never subtrees; a working link, a link outside the checkout and a real file are never touched, and nothing is backed up, since a dangling link holds nothing.

### Plain .mjs, no toolchain

Every Node script here is `.mjs` with no build step, no `package.json`, and no `node_modules` — `node --check` is the whole syntax check and `node --test` the whole test runner. Files are run straight out of the repo through the managed symlinks (`node ~/.config/tmux/tmux.mjs watch`, `#!/usr/bin/env node` on `claude-statusline-hook.mjs`), so editing one is the deploy.

**There is no `python3` anywhere in the bootstrap path, and it should stay that way.** Four steps used to shell out to embedded python heredocs — the two JSON merges (`~/.claude/settings.json`, `~/.docker/config.json`), Firefox's `profiles.ini` parse, and the `content-prefs.sqlite` zoom write — which made python an undeclared runtime dependency of a repo that otherwise needs only bash, node and mise. All four are `.mjs` now: `shared/lib/json-file.mjs` holds the merge-don't-own invariant for the JSON callers, and `linux/setup-apps.mjs` does the INI parse by hand and the sqlite write through `node:sqlite`. Anything new that needs to parse or edit structured data belongs in a tested `.mjs`, not in a heredoc.

All bootstraps, updates, and `linux/setup.sh` reach Node through **`run_node` (`mise -C "$ROOT_DIR" exec node@lts -- node ...`)** in `shared/lib/bootstrap.sh`, never a bare `node` and never a bare `mise exec -- node`: once `~/.config/mise` is linked, an exec with no tool named installs *every* missing tool in the global config first, which would turn an early helper step into a silent full toolchain install. `node` comes only from mise (`node = "lts"` in the mise config; it is in neither the Brewfile nor `packages.txt`), so `mise exec node@lts` installs it on demand at any point in bootstrap.

This was briefly TypeScript, run through Node 24's type stripping. It got reverted, and the reasoning is worth keeping so it isn't re-litigated: of the three bugs that actually shipped in `createStatusPublisher`, `tsc` caught exactly one (`pill` used but never imported) and any linter's `no-undef` catches that same one. The two that needed real finding — a missing `set-option` verb, and a doubled cache read whose fallback lacked the try/catch of the call above it — were invisible to it. **The test caught those, and the test is what earned its keep.** Against one linter-grade catch, TypeScript wanted a `node_modules`, a Node ≥22.18 floor, ~30 non-null assertions, and a handful of `x === undefined` guards that are dead at runtime because `Number.isFinite(undefined)` is already false. It also added a silent failure mode this repo did not have: a non-erasable construct (an `enum`, say) throws at load, `main()` swallows it, and the status line just goes blank.

What survived the revert, because it was never really about types: `hookAgent` takes plain `{ pid, parent, names }` rows, and `status-renderer.mjs` formats models and quotas. See `docs/javascript.md` for a reading guide.

If typing ever seems worth revisiting: the bar is a bug class the tests genuinely cannot reach, and JSDoc with `checkJs` gets most of the way there without changing what runs.

### Line endings

`.gitattributes` enforces `eol=lf` for `*.sh`, `*.fish`, `*.conf`, `*.ini`, and other text files so commits from any host (including Windows) land as LF — the only line-ending bash and `/etc/`-style configs can parse on macOS or Linux.

### Linux-specific quirks

The Linux desktop is **Wayland-only**: Hyprland installed alongside Fedora's stock GNOME (both offered at the GDM login screen). Fedora's own repos don't carry the Hyprland ecosystem or `ghostty` — `queue_listed_packages()` enables their two COPRs first (`sdegler/hyprland`, `scottames/ghostty`) before resolving `packages.txt`. `hyprmoncfg` is installed from its upstream GitHub release rpm by `install_hyprmoncfg` in `linux/bootstrap.sh` (bootstrap and every `update.sh` run; `packaging-checksums.txt` verifies the download): the `paolino/hyprmoncfg` COPR it used to come from stopped at 1.17.0 on 2026-09-01, and upstream 1.20–1.25 are the fixes for an external monitor that stays dark after DPMS display sleep (upstream issue #67), which is what a Dell left plugged in overnight did on 2026-11-05. It also removes that COPR when it finds it enabled. The old X11 stack (i3, polybar, picom, xsettingsd, autorandr, Xresources) and the previous Ubuntu-specific fixes (Intel WiFi/Bluetooth udev rules, WiFi regdomain, power-profile AC/battery auto-switch, Chrome apt-arch pin) have been removed from the repo; git history has them if ever needed. This machine is different hardware from the old Ubuntu laptop those fixes targeted, and the trimmed-down setup intentionally doesn't try to guess replacements — add back only what a given machine actually needs.

- **Hyprland config** (`linux/configs/hypr/hyprland.lua`; the reasons behind its settings are in `docs/hyprland.md`, and settings equal to Hyprland's defaults are left out): Hyprland's Lua config format (hyprlang `.conf` support is removed entirely in Hyprland 0.57; this repo ported fully rather than keep a config format on a deprecation countdown). Per-monitor scale (1.33333x on the laptop panel and on unmatched outputs — a 1920x1200 logical workspace on the 2560x1600 panel) via `hl.monitor({...})`, with generated profile rules loaded from `hyprmoncfg-monitors.lua` by the guarded loader hyprmoncfg itself maintains on the last line; built-in blur/rounding/animations; `kb_options = ctrl:nocaps` and `repeat_delay/rate` for input. The polkit auth agent is `mate-polkit` (`/usr/libexec/polkit-mate-authentication-agent-1`): GTK3, so its password prompt gets adw-gtk3-dark like every other GTK app. It replaced `lxpolkit`, which is GTK2 — no installed theme covers GTK2, so its prompt (1Password's system unlock, pkexec) drew in the old default look. Fedora has no `polkit-gnome`; `hyprpolkitagent` exists in the sdegler COPR but is Qt Quick, so it would not match the GTK apps. Hyprland only detects `hyprland.lua` vs `hyprland.conf` at compositor **startup**, not on `hyprctl reload` — use `Hyprland --verify-config --config <path>` to validate changes without restarting. **Every dispatch payload is Lua too**, over `hyprctl` and over the IPC socket alike: `hyprctl dispatch 'hl.dsp.focus({ workspace = 2 })'`, not `hyprctl dispatch workspace 2`. Quickshell's convenience wrappers (`HyprlandWorkspace.activate()`) still emit the legacy syntax and fail with a log warning rather than an error, so the bar sends Lua strings through `Hyprland.dispatch()` instead.
- **Terminals** (full background in `docs/terminals.md`): kitty is the default (`$mod+Return`, `DockerMenu.qml`), Ghostty the dev box terminal and Linux fallback (`$mod+t`). Rules that are easy to break:
    - **No single-instance and no Ghostty server.** Ghostty leaks memory per closed window and frees it only on exit. Fedora's desktop entry forces `--gtk-single-instance=true` and D-Bus activation, so `linux/setup-apps.mjs` (run by `linux/setup.sh` and `update.sh`) shadows it.
    - **The two configs mirror each other** (Berkeley Mono 16, VSCode Dark, opaque), and neither has split or tab bindings: tmux owns those.
    - **Linux-only values go in a config file, never a launch flag.** kitty has `include ${KITTY_OS}.conf`; Ghostty has `config-file = ?~/.config/ghostty-linux.conf`, which `linux/links.json` links from `linux/configs/ghostty/linux.conf`. Both includes stay last, since later values win.
    - **kitty's faces are addressed by `postscript_name=`** (macOS cannot find the obliques by family and style), and `linux/configs/fontconfig/fonts.conf` must keep forcing `spacing=100`, or bold and italic silently fall back to FiraCode on Linux. Verify with `kitty --debug-font-fallback`.
    - **`kitty/start-tmux.sh` is kitty's shell**: it opens tmux without loading fish first, and falls back to fish.
    - `SUPER` binds in both configs only fire on macOS; Hyprland claims them first.
- **Companion stack**: Quickshell (`shell.qml`) provides the Hyprland bar, Wi-Fi/Bluetooth status, system tray, audio, battery, metrics, weather, and Docker status, plus the notification server, quick settings, the volume/brightness indicator and the workspace overview (see **Desktop shell** below); rofi 2.0 (`config.rasi`), hyprlock + hypridle, hyprpaper (wallpapers live in the separate public `vishnukg/wallpapers` repo, which `sync_wallpapers` in `linux/bootstrap.sh` clones straight into `~/.local/share/wallpapers` from bootstrap — over SSH so the clone can push, falling back to read-only HTTPS when SSH cannot authenticate yet — and pulls from `update.sh`; hyprpaper shows a pre-scaled copy through a link kept by `linux/scripts/wallpaper.mjs`), grim/slurp, wl-clipboard. dunst (`dunstrc`) remains only as the fallback notification server.
- **Weather icons**: the bar asks wttr.in for `%C|%t|%S|%s` — condition *name*, not `%c`'s colour emoji — and `weatherIcon()` maps that name to a Nerd Font `nf-md-weather-*` glyph, so weather looks like every other bar icon. The keyword tests run in severity order (thunder → ice → fog → sleet/freezing → snow → rain → cloud → clear); order matters, e.g. fog is checked before "freezing" so "Freezing fog" isn't drawn as sleet. `%S`/`%s` (sunrise/sunset) pick the sun-vs-moon variant for clear and partly-cloudy skies.
- **Bar logic lives in `linux/configs/quickshell/bar-logic.mjs`**, not in the QML. The ordering-sensitive pure functions — `weatherIcon`, `weatherColor`, `weatherCelsius`, `loadColor`, `clockMinutes`/`isNight`, and `deviceKind`/`kindRank` — are an ES module that `shell.qml` and `AudioMenu.qml` import (`import "bar-logic.mjs" as BarLogic`), so `tests/linux/bar-logic.test.mjs` can cover them under `node --test` while the QML keeps only the thin wrappers that read its own properties. Glyphs are `\u{...}` escapes there for the same reason as in `status-renderer.mjs`: they are Private Use Area code points that editors and terminals silently drop. The module must also stay inside what Quickshell's V4 engine parses, which is narrower than Node: an optional catch binding (`catch {`) passed every `node --test` run and stopped the whole bar loading, so a test greps for it. (Googlebook-style desktop widgets were built on this module and Quickshell on 2026-11-02, then removed as clunky; git history has them, `f77494a`.)
- **Bar layout** (`BarGroup.qml`): the row opens with the workspace pills (moved there from the centre of the island on 2026-11-09, replacing the Files/Firefox/kitty/Ghostty launchers that sat at the left end from 2026-11-07; `$mod+d` (`Launcher.qml`) is the launcher, and git history has `AppLauncher.qml`). Right of the workspaces, past a spacer, items are grouped weather │ Docker │ resources (CPU, memory, disk) │ tray apps (1Password, ...) │ sound │ Wi-Fi │ battery │ quick settings │ clock. Brightness, night light, the power profile, Bluetooth and the monitor switcher were moved off the bar into quick settings (slider, tiles, and the Bluetooth/Displays detail pages); Wi-Fi went with them and came back as its own item and dropdown on 2026-12-26 (**Wi-Fi** below); audio stays for its output picker, with **one uniform gap between every item** (each item's 9px hover padding plus the row's 4px spacing) and nothing drawn between groups. A faded 1px hairline used to mark group boundaries (chosen from rendered mockups over group pills, dots and floating islands); once quick settings had absorbed most items the lines read as clutter, then an extra group gap did too, so both went. `BarGroup` is purely structural (a `RowLayout`, no surface, `Layout.fillWidth: false` — a nested Layout defaults to filling, and an *empty* group (the tray with no apps) then split the free space with the spacer, sliding the right-hand items toward the middle with a hole between disk and sound; the tray group also hides on `trayRepeater.count`, never on its own `implicitWidth`, which a hidden layout reports as 0 so it could never come back), and nothing on the bar has a surface but the bar itself — the clock lost its old background too. Icons are deliberately all white: per-group tints were tried (saturated tmux accents, then a muted equal-lightness OKLCH set, then on 2026-11-07 glyph-only pastels) and dropped each time, because colour stays reserved for state (see below). A `↓down  ↑up` network readout (from `/proc/net/dev` deltas) sat after disk until 2026-11-07; git history has it.
- **Desktop shell** (built 2026-11-02 under two rules: *efficient* — nothing polls what it can subscribe to, nothing animates at rest, every transient surface exists only while shown — and *stable* — Fedora/existing-COPR packages only, everything validated before it is applied, every theme step falls back to the old look):
    - **Quickshell is a user unit** (`initd-quickshell.service`, `Restart=on-failure`, five tries a minute, `KillMode=process` so apps it launched survive a restart). `hyprland.lua` restarts it from the autostart chain after importing the session env; it used to be a bare `hl.exec_cmd("qs")`, so one crash meant no bar until the next login. Restart it with `systemctl --user restart initd-quickshell`; logs are in `journalctl --user -u initd-quickshell`. **Every `qs ipc` call needs `--any-display`**: Quickshell records its display as "unk" however it is launched, so without it the call matches no instance and silently does nothing (the brightness-key and night-light pings had been failing that way).
    - **Wallpaper and fixed blue palette** (`linux/scripts/wallpaper.mjs`, linked into `~/.config`): `$mod+SHIFT+w` picks (rofi grid: a collection, then an image, thumbnails cached in `~/.cache/initd/thumbnails`, four `magick` at a time), `$mod+CTRL+w` goes to the next in the collection, quick settings toggles hourly rotation (`initd-wallpaper-rotate.timer`; the service has `ConditionPathExists` on the flag, so while rotation is off not even node starts). `hyprpaper.conf` points at `~/.local/state/initd/wallpaper`, a link to the current image **pre-scaled to the largest monitor** in `~/.cache/initd/wallpapers`; `wallpaper.mjs ensure` runs before hyprpaper at every login. The desktop uses a fixed dark obsidian + sky-blue palette directly across `Theme.qml` (`BarLogic.THEME_DEFAULTS`), `rofi/config.rasi`, `hyprlock.conf`, `linux/configs/gtk-3.0/gtk.css`, `linux/configs/gtk-4.0/gtk.css`, and GNOME's `accent-color = blue` (no dynamic theme generation or `matugen`). **`Theme.qml` has no colour easing**: a `Behavior` on a Singleton's property segfaults Quickshell 0.2.1 at load.
    - **Notifications** (`Notifications.qml`, `NotificationCard.qml`): Quickshell is the `org.freedesktop.Notifications` server. Banners top-right (3 s, app requests clamped to 2-8 s by `bannerTimeout`, critical until dismissed, hover pauses), history of 50 in quick settings, Do Not Disturb. Banners are a `ScriptModel`, not a bare array — with the array every removal rebuilt every banner and restarted their timers. dunst is the fallback: its D-Bus activation file starts it if a notification arrives while qs is down, and the unit's `ExecStartPre=-pkill -x dunst` hands the name back (tested both ways).
    - **Quick settings** (`QuickSettings.qml`, `$mod+a` or the bar button left of the clock, whose number is the notification count). The Bluetooth tile and the Displays row have a `›` that opens a detail page in the sheet (Esc steps back): Bluetooth lists paired devices; Displays shows the connected monitors and the hyprmoncfg profiles to switch between, plus "Arrange displays…" (`hyprmoncfg tui` in kitty). Tiles: Bluetooth (a full row, since five tiles are left in two columns), night light, Do Not Disturb, power mode, wallpaper, rotation and keep-awake tiles (an `IdleInhibitor` on each bar window), volume and brightness sliders (brightness through `brightness.sh set`, one at a time, always finishing on the latest value, so the slider reaches the Dell over DDC too), media, power actions that need a confirming second click within 3 s, and the notification history. Closes on Esc or any outside click (`HyprlandFocusGrab`); a click on the bar button that triggered that close does not reopen it (`panelClosedAt`).
    - **Volume/brightness indicator** (`Osd.qml`): a pill top right, centred under the focused screen's quick settings button (each bar registers its button; `placeOsd` measures it when the pill opens), and notification banners step down below it while it is up (`topOffset`) instead of overlapping. Driven by PipeWire's own volume/mute signals (so mixers count too) and the brightness keys' refresh ping; held back for 3 s after start and while quick settings is open.
    - **Workspace overview** (`Overview.qml`, `$mod+o`): every workspace on the focused monitor in miniature with a single-frame `ScreencopyView` per window (hidden workspaces included). Captures are full-resolution — `constraintSize` only sizes the item — so it measured 27 -> 111 MB of qs GPU memory while open, back to 29 MB on close.
    - **Window switcher** (`AltTab.qml`, Alt+Tab): the open windows most-recently-used first as a row of still previews; every Alt+Tab press selects the next window along (Alt+Shift+Tab back) and the focus follows 150 ms after the last press, the row staying up 0.6 s after it, so one press is the previous window and a second press while the row is up is the one before that. The list is `switcherOrder()` in `bar-logic.mjs` (mapped, unhidden toplevels by `focusHistoryID`, the active window pinned first), taken once at open so the row never reshuffles under the selection; the binds call the bar's `altTab <step>` IPC. **There is deliberately no "release Alt to commit"**: Hyprland suppresses a bare Alt release bind once Alt+Tab has fired (`src/keybinds/Manager.cpp`, `suppressSubChords`), and a release bind inside a submap never matches because a release is resolved against the submap active at the key's *press*; both were tried on 0.57.1 and never fired. It replaced `rofi -show window`.
    - **Launcher** (`Launcher.qml`, `$mod+d` or the Copilot key): a centred frosted card over the installed apps, created only while open. rofi (`rofi/config.rasi`) stays for the wallpaper picker and the exit prompt: the same card, 32 px Adwaita icons, and the fixed blue obsidian palette inline.
    - **Lock screen** (`hypr/hyprlock.conf`): the current wallpaper blurred (not a screenshot — even blurred one shows what was on screen), clock, date, pill field, battery, now playing. `tests/linux/hyprlock-config.test.mjs` validates it without locking anything — hyprlock parses its config before connecting to Wayland, so `--display` a nonexistent socket prints any "Config error" and exits.
    - **Efficiency review (2026-11-02)**: measured, not guessed — idle draw ~3.6 W on battery with the screen on (`/sys/class/power_supply/BAT0/power_now` is readable without root; RAPL is not), the bar's 3 s readouts cost at most ~0.1 W (shown vs hidden, averaged), the user session starts in under a second, and system services are already lean (cups socket-activated, zram swap, tuned `balanced-battery` with `balance_power` EPP, Wi-Fi power save on battery, HDA power save on). Changes made: the idle dim/suspend above, and no accessibility bus (`GTK_A11Y=none`, `NO_AT_BRIDGE=1` in `hyprland.lua`, exported to activation; ~15 MB and two processes per session). Considered and kept: hyprpaper (104 MB; Quickshell could draw the wallpaper for ~16 MB, declined so a bar crash cannot blank the wallpaper), the gvfs volume monitors and GOA (~90 MB; Nautilus needs them for USB drives and phones), Xwayland (67 MB; disabling it would break any X11-only app), tuned (70 MB of Python; it is what produces the 3.6 W), firewalld.
    - **Motion**: workspaces `slidefade 15%`; per-surface entrances by layer rule (banners from the right, quick settings and the indicator down from the bar). Window open/close timing is unchanged (it is perceived latency).
    - **Quickshell traps hit here**: on the Overlay layer a `TapHandler` never fires (hover does; a `MouseArea` works), so overlay surfaces use `MouseArea` for clicks; a `WheelHandler` never fired on layer surfaces either. Inside a `LazyLoader`, `foo: foo` binds a property to itself when the property and an outer id share a name — hence `center: notifications` in shell.qml.
- **Live-reload caveats** (`settings.watchFiles`): two edits do *not* show up until `qs` is restarted (`systemctl --user restart initd-quickshell`). A **new export** in `bar-logic.mjs` (and in practice a component that changes type, e.g. `BarGroup` going `Rectangle` → `RowLayout`) — the reload keeps the module instance it already imported, so the new function reads as `undefined`; and any edit that **replaces the file** rather than writing it in place (`sed -i`, editors that save via rename) — the inotify watch stays on the old inode and reloads silently stop. GPU memory also accumulates across many reloads (~27 → ~125 MB in one editing session); a restart clears it.
- **Bar colour**: `BarItem` has a single `foreground`, so colour is per item, not per glyph — icon and number always match. Colour means *state*, never decoration: `weatherColor()` is a temperature ramp that stays flat through the mild band (12–25 °C), deepens through blue below 12 °C and through amber to red above 25 °C, reading the unit off the string so a °F reading converts first, `loadColor()` ramps CPU and memory neutral → amber at 70% → red at 90%, and battery and audio-mute keep their own. Docker and the clock are deliberately flat `#e8eaf0` — a count and a backlight level have no severity to signal.
- **Bar interaction model** (`BarItem.qml`): hovering an item shows a `BarTooltip` label below it — title plus current reading — and clicking is reserved for items that *do* something: Docker opens the rofi container menu, weather fires the wttr.in notification, audio opens `AudioMenu`. CPU, memory and battery are hover-only. Tray apps open their own native menu (`QsMenuAnchor` in `TrayIcon.qml`); Wi-Fi opens `WifiMenu`, Bluetooth and displays are quick settings pages, and the clock still opens `CalendarPopup` on click — dropdowns are for menus, tooltips are for readouts. Audio is the one item with a right-click too (`secondaryClickable`/`onSecondaryClicked` on `BarItem`): its left-click had to be handed to the device picker, so one-click mute moved to the right button rather than disappearing.
- **Audio device picker** (`AudioMenu.qml`, rows via `MenuRow.qml`): left-clicking the audio item opens a popup listing every PipeWire output and input endpoint; clicking one writes `Pipewire.preferredDefaultAudioSink`/`preferredDefaultAudioSource`, which is the *configured* default WirePlumber persists to `~/.local/state/wireplumber/default-nodes` — not a session-only override. `endpoints()` filters `Pipewire.nodes` by the composite `PwNodeType.AudioSink`/`AudioSource` flags and drops `isStream` nodes, so per-application streams and the output half of a filter chain stay out of the list. Devices are classified by **node name**, not `properties`: `properties` is only populated for nodes bound by a `PwObjectTracker` and this list deliberately binds none of them, whereas `name`/`nickname`/`description`/`isSink`/`type` are constant and readable unbound. The `deviceKind()` tests run in a fixed order because HDMI and USB endpoints are ALSA devices too — they must be matched before the generic `alsa_` test claims them as `Built-in`. Rows are grouped Built-in → USB → HDMI → Bluetooth → AirPlay → Virtual, so the laptop's own speaker and mic keep a stable position regardless of what is plugged in. Labels prefer the attached display's own name over `node.nickname` ("Speaker", "HDMI 1"), which in turn beats `description` (it repeats the sound card name); the kind tag on the right is what disambiguates two devices that both call themselves "Speaker". **Neither the display name nor the "is anything plugged in?" answer comes from PipeWire's node properties** — both hang off the sound card's *port* (`device.product.name`, lifted from the monitor's ELD, and the port's availability), and Quickshell's Pipewire service exposes nodes only, no devices and no routes. `linux/scripts/audio-ports.mjs` reads `pactl --format=json list cards` and emits a JSON map of attachment state and display name, which `portProcess` reads as an ALSA-port map joined to an endpoint by the port token its name embeds between double underscores (`...HiFi__HDMI1__sink`). Empty ports are filtered out of both lists, so an unused HDMI socket is not a dead row you can select. Two rules keep that from hiding something real: only an explicit `not available` counts as empty (a port that cannot detect presence reports `availability unknown`, and the built-in speaker and mic report exactly that), and every lookup fails open — an endpoint the map says nothing about, which is every Bluetooth, AirPlay, and filter-chain node, is always shown and never renamed. Duplicate port tokens across cards are omitted so lookups fail open instead of borrowing another card's state. The current default is kept in the list even if its port reads empty, so the checkmark always has somewhere to sit; in practice WirePlumber refuses to make an unavailable sink the default at all, so that guard is only covering the window where the map is stale. The script re-runs on every menu open rather than on a PipeWire signal, because plugging a monitor in or out does not change the sink set at all — all three HDMI sinks exist whether or not anything is attached.
- **Bar readouts poll nothing they can read or subscribe to**: CPU and memory come from `FileView` reads of `/proc/stat` and `/proc/meminfo` on the 3s tick (CPU is the jiffies delta between two reads, iowait counted as idle; memory shows used only (available and total are in the tooltip), where used is MemTotal minus MemAvailable **minus `GPUReclaim`** — the xe driver's reclaimable buffer pool, ~1.9 GB here, which the kernel shrinks under pressure but `MemAvailable` (and so `free`) counts as used; without it the bar read ~4.3 GB for ~2.4 GB of real use, and kernels without that line fall back to plain MemAvailable), parsed by `cpuTimes`/`cpuPercent`/`memoryUsage` in `bar-logic.mjs`. It used to be `top -bn1 | awk; free | awk` — five processes every 3s, ~200ms of it top sampling. The Wi-Fi item's connected/dimmed state is a binding on `Quickshell.Networking` (NetworkManager's D-Bus signals) instead of `nmcli device status` every 3s. Brightness is a `FileView` read of `/sys/class/backlight/<device>/brightness` over `max_brightness` (`backlightPercent()`; the device is discovered once at startup) while the laptop panel is focused, and of the level file `brightness.sh` publishes under `$XDG_RUNTIME_DIR/initd-brightness` when an external monitor is (`externalBrightness()`; asked over DDC once on a focus change or when quick settings open, never polled), and Docker is gated on `/run/docker.pid` existing — dockerd writes it on start and removes it on exit, so only a running daemon gets a `docker ps`; asleep shows `–`. Two timer processes remain, both every 5 min: the night-light `pgrep` (the toggle script already pings the bar on every change, so this only catches gammastep dying), and `df -P -B1 /` for the disk item, which shows free space on `/` with the used share driving the colour ramp — free space sits behind `statfs()`, which no `/proc` or `/sys` file exposes, so it is the one readout that has to be a process (`diskUsage`/`formatGiB` in `bar-logic.mjs`). **nm-applet itself stays**: it is NetworkManager's secret agent, so the Wi-Fi password, VPN and 802.1X prompts are its dialogs, and `Quickshell.Networking`'s `connect()` takes no credentials.
- **Wi-Fi** (`WifiMenu.qml`, the bar item left of the battery, over `Quickshell.Networking`; not in quick settings): the icon is drawn (`WifiIcon.qml`, a `Shape`; the Nerd Font fans are square-cut or thin and have no levels), its outer arcs fading below 60% and 35% signal, dimmed while not connected and struck through while off, and `BarItem`/`MenuRow` take it through their `drawnIcon` slot; the tooltip has the network name and signal. The dropdown has the on/off switch, the networks in range (`wifiNetworkList`: one row per name, connected, then saved, then signal; scanning only while the menu is open; click to connect or disconnect) and "Network settings…" (`nm-connection-editor`). An unsaved secured network gets its password through nm-applet, which keeps running headless as NetworkManager's secret agent though its tray icon is filtered out; the menu closes first, because its popup grab would hold the keyboard the dialog needs. `shell.qml` finds the adapter once and the item hides on a machine without one.
- **Bluetooth** (quick settings → Bluetooth `›`, over `Quickshell.Bluetooth`; the bar item and `BluetoothMenu.qml` are gone): adapter switch, paired devices (connected first, battery in the tag, click to connect/disconnect), and a "Bluetooth settings…" row that opens `blueman-manager` for pairing new devices, audio profiles and sending files. **blueman-applet still runs, headless**: `linux/setup.sh:configure_blueman_headless` appends `'!StatusIcon'`, `'!ShowConnected'` and `'!StatusNotifierItem'` to `org.blueman.general plugin-list` (StatusIcon alone is not enough: blueman loads a disabled plugin whenever another depends on it, and ShowConnected does, so the tray came back at every login until 2026-11-05), which stops it spawning `blueman-tray` (~50 MB) while keeping `AuthAgent` (BlueZ's PIN/passkey agent — Quickshell provides none) and `TransferService` (OBEX receive). Unloading that plugin live fires blueman's plugins-changed handler, which relaunches `blueman-tray` one last time, so the step reaps it after a second. The tray shows only the items `trayRole()` calls `other` (one filtered Repeater of `TrayIcon.qml`), so nm-applet and blueman stay off the bar while running headless; a nm-applet-specific Wi-Fi icon and styled tray menu that the filter made unreachable were removed on 2026-11-07. 1Password's autostart still waits for `org.kde.StatusNotifierWatcher` on the bus (up to 10 s): Electron registers its tray icon once and never retries, so started alongside Quickshell at login it ran with no icon. The same holds after `systemctl --user restart initd-quickshell` — nm-applet and blueman re-register with a new watcher, 1Password does not until it is restarted. `trayRole()` also hides any blueman SNI item, covering a session that still has `blueman-tray` from before.
- **Display profile switcher** (quick settings → Displays; logic in `Displays.qml`, the page in `QuickSettings.qml`; the bar's monitor item is gone): a read-only **Connected** section (one row per output: `2560x1600 · 120 Hz · 1.33x`) over a clickable **Profiles** section that runs `hyprmoncfg apply <name>`. All of it comes from a single `hyprmoncfg status --json` call — profiles with `active`/`recommended`, monitors with mode/scale/make/model/`internal`, and daemon state — so unlike the audio menu there is no helper script to parse anything. **`apply` must be passed `--confirm-timeout 0`**: it otherwise prompts `Keep this configuration? [y/N]`, and with no tty on the other end it reads EOF, *reverts the profile*, and exits 1. That gives up the revert-on-timeout safety net, which is the right trade here only because every profile in the list was saved from a layout that already worked. hyprmoncfg validates before it commits and refuses what it cannot lay out (a profile saved against a different external monitor typically fails `layout overlaps: DP-1 intersects eDP-1`), and since the popup has already closed by then, the first stderr line is surfaced through `notify-send` or the reason would be lost entirely. The switcher only *picks* between saved profiles — creating and arranging them stays a `hyprmoncfg tui` job, because the CLI's `save` only snapshots the current state and there is no command to set a monitor's mode. Going around it with `hyprctl keyword monitor` is not an option: the daemon owns the generated `hyprmoncfg-monitors.lua` and reasserts the layout on every monitor event.
- **Current idle/suspend/lid behavior**: hypridle dims the backlight to 20% after 5 min idle (`linux/scripts/idle.sh dim`, linked to `~/.config/idle.sh`: never brightens a screen already below 20%, and on input restores exactly the saved level, only if it dimmed — the brightness indicator ignores it because only the brightness keys' `refreshBrightness` ping may show the pill), locks after 10 min, turns the display off 30 s later, and **on battery only** suspends at 20 min (`idle.sh can-suspend`: needs `ADP1` (the ACPI adapter, which also reports USB-C power) offline and a battery reading `Discharging` — never the USB-C (UCSI) supplies' `online` flag, which stayed `1` for minutes after an unplug on 2026-11-08 once the controller timed out a command, and never the battery alone, since a full battery on a charger can read `Discharging` for a moment — and no MPRIS player Playing; plugged in it never suspends). The shell logic is in a script rather than inline because hyprlang rewrites `$name` and `{{ }}` in commands. Earlier: hypridle locked the session after 10 min idle and turned the display off 30 s later (lock first, so hyprlock is already drawn when the screen wakes; the old i3 setup only went dark). systemd-logind suspends on lid close on battery but **ignores the lid on external power** (`linux/configs/logind/initd-lid-switch.conf`, copied into `/etc/systemd/logind.conf.d/` by `linux/setup.sh:configure_lid_switch`, which reloads logind with SIGHUP; a restart would end every session). This is what makes clamshell mode hold: logind's docked check counts only *enabled* external connectors, and Hyprland's DPMS off disables the output, so hypridle's 630 s screen-off used to make a closed laptop suspend with the monitor still attached. `misc.allow_session_lock_restore = true` lets a fresh hyprlock take over a lock whose surfaces were lost (TTY recovery steps in `docs/linux-monitors.md`). Hypridle also requests a session lock through `loginctl` before sleep, which invokes `hyprlock`, then waits for Hyprland's session-lock confirmation (`inhibit_sleep = 3`) before releasing its delay inhibitor. `hyprmoncfgd` selects and applies monitor profiles for hotplug and lid events.
- **System fixes** that need sudo: `video` group membership (backlight is `root:video`; required for the XF86MonBrightness keybinds — takes effect after re-login), disabling idle daemons this machine gets nothing from (`disable_unused_daemons`: `ModemManager` — no modem on this hardware; Fedora's `abrt*` crash reporter — ~57 MB resident, only useful for filing Fedora bug reports; `rsyslog` — ~28 MB to duplicate the journal into `/var/log/messages`; `packagekit` masked; plus `NetworkManager-wait-online`, `stratisd`, `switcheroo-control`, `mdmonitor`/`raid-check`, and `atd`; `crond`, `sssd`, `intel_lpmd`, `thermald`, and `tuned` are deliberately kept), full-RAM `zstd` ZRAM (`configure_zram` copies `linux/configs/zram/zram-generator.conf` into `/etc/systemd/zram-generator.conf`), kernel VM/NVMe/inotify/BBR sysctls (`configure_sysctl` copies `linux/configs/sysctl/90-initd.conf` into `/etc/sysctl.d/` and `linux/configs/modules-load/90-initd-bbr.conf` into `/etc/modules-load.d/`, loads `sch_fq`/`tcp_bbr`, and applies via `systemd-sysctl`), persistent journal cap (`configure_journald` copies `linux/configs/journald/90-initd.conf` into `/etc/systemd/journald.conf.d/`, capping logs at 250M / 2 weeks), DNF5 parallelism (`configure_dnf` copies `linux/configs/dnf/90-initd.conf` into `/etc/dnf/libdnf5.conf.d/` for `max_parallel_downloads=10`), wakeup on the USB root hubs (`configure_wakeup_sources` copies `linux/configs/udev/90-initd-wakeup.rules` into `/etc/udev/rules.d/`, so plugging the USB-C monitor into the sleeping, closed laptop wakes it into clamshell mode; retired once when the Dell flickered at 120 Hz, back since it runs at 60 Hz — `docs/linux-monitors.md`), Wi-Fi power save off on AC and on on battery (`configure_wifi_powersave`: a NetworkManager dispatcher script, run on every connection "up" because NM turns power save back on at each activation, plus a udev rule on the Mains supply that re-runs it on plug and unplug; with power save on, router pings ranged 1.3-16 ms and SSH typing to the dev box felt it), and Bluetooth in the initramfs (`configure_initramfs_bluetooth` copies `linux/configs/dracut/initd-bluetooth.conf` into `/etc/dracut.conf.d/` and runs `dracut -f --regenerate-all`, so a Bluetooth keyboard can type the LUKS passphrase; dracut copies the pairing from `/var/lib/bluetooth` in, so a newly paired keyboard needs that rebuild re-run by hand), and the firewall closed above port 1024 (`configure_firewall`: Fedora's `FedoraWorkstation` zone accepts every port from 1025 to 65535, TCP and UDP, from any network joined, which exposed `passim` (27500), LLMNR (5355) and any dev server bound to 0.0.0.0 to a cafe's Wi-Fi; the range is removed from the default zone, saved and running config both — never `--reload`, which would drop Docker's runtime zone state — and only `mdns` (Avahi finding the AirPlay speakers and printers) and UDP 6001-6129 come back. That range is AirPlay: PipeWire's RAOP sink binds 6001/6002 per stream and counts up for `MAX_PORT_RETRY` (128) ports, and the speaker's timing requests can arrive before PipeWire's first packet would let conntrack pass them. The step compares exact `--list-ports` entries and removes before it adds, because firewalld's query and add both treat a port an open range covers as already present, and makes one `firewall-cmd` call per change: its `--permanent` zone options are one if/elif chain, and a combined `--add-service`/`--add-port` call failed and applied neither). These are applied by `linux/setup.sh`, which also does several non-sudo fixes: it masks the `hypridle`/`hyprpaper` **user units** (their upstream units bind to `graphical-session.target`, so they would also start inside GNOME — where hyprpaper segfaults — and race the `hl.on("hyprland.start", ...)` autostart block that this repo uses instead), wires `hyprmoncfgd` to `graphical-session.target` instead of its packaged `default.target` (a managed drop-in adds `ConditionEnvironment=XDG_CURRENT_DESKTOP=Hyprland`, so it starts only once Hyprland is up and the env is imported — its first apply used to fail with an empty `hyprctl instances` and wait for a poll — and never under GNOME). The one-way migrations off Waybar and the old X11 clamshell script, and CopyQ (dropped for its ~120 MB clipboard-history server + monitor footprint; unused), have been removed now that they are complete — git history has them.

- **Session target shim** (`linux/configs/systemd/user/initd-hyprland-session.service`): a `Type=oneshot`/`RemainAfterExit=yes` unit running `/usr/bin/true`, started from the `hyprland.start` autostart block after `dbus-update-activation-environment` and `systemctl --user import-environment`. It exists purely so `graphical-session.target` is reached under Hyprland the way it is under GNOME — user services that key off that target (and the portals) would otherwise never come up in this session. It also `Wants=oo7-daemon.service`: Fedora 45 replaced gnome-keyring with oo7 as the Secret Service, and oo7-daemon is not bus-activatable — GNOME starts it from `gnome-session-services.target`, which Hyprland never reaches. Without it nothing serves `org.freedesktop.secrets` (gh's token, Wi-Fi secrets), `gh auth token` comes back empty so bootstrap re-prompts `gh auth login`, and `pam_oo7`'s login helper times out after 120 s with no daemon to hand the login password to. The first login with the daemon running migrates `~/.local/share/keyrings/login.keyring` into oo7. It is a managed link like any other config, not something bootstrap enables.

- **Speaker audio**: nothing in bootstrap touches it. The XPS 13 DX13260 sidecar-amp quirk (`options snd_soc_sof_sdw quirk=65536`) is upstream from Linux 7.2 and its setup.sh step was removed in `4546274`; the SOF speaker DRC is left at its default (`dfbaa62`). Git history has both, plus the old codec-only filter-chain EQ. If the speakers ever want voicing, tune it by ear (EasyEffects is installed) and bake the result into a PipeWire filter chain; `AudioMenu.qml` already filters filter-chain nodes out of the picker.
- **Brave is installed alongside Firefox** (`linux/setup-apps.mjs`, run by `linux/setup.sh` and `--brave-only`): installed from Brave's official rpm repo by `ensure_brave` (the default browser 2026-11-09 → 2026-12-19; Firefox holds it again, as it did from 2026-11-08), launcher at 120% interface scaling, and its Chromium-layout profile written with `linux/configs/brave/appearance.json` (zoom, fonts) plus `preferences.json` and `local-state.json`, which are dotted preference paths captured from a hand-configured profile (Leo/Rewards/Wallet/News UI off, full URLs, Google search in normal and private windows, P3A and metrics off; the README there lists them). Capture more by diffing a fresh profile's `Preferences` against the configured one; extensions cannot be installed this way and stay manual. Brave must be closed for the profile files to be written.
- **Firefox is the default browser, otherwise unmanaged except for text size, density, window buttons and default zoom**: no `ensure_firefox` step and no entry in `packages.txt` — install it however you like (Fedora Workstation ships it). `linux/setup-apps.mjs firefox` makes `org.mozilla.firefox.desktop` the default through `xdg-settings` (`~/.config/mimeapps.list`, read by Hyprland's `$mod+SHIFT+Return` bind and by GNOME) whenever that entry is installed. The profile runs Firefox's own default theme and settings: the old `user.js`/`userChrome.css`/`userContent.css` customisations (titlebar, density, compact-dark theme, fonts, VAAPI force, memory prefs) were removed on 2026-11-08. What `linux/setup-apps.mjs firefox` still does: it links `linux/configs/firefox/user.js` into the profile — normal density (`browser.uidensity = 0`; compact left the address bar cramped) and the switch that loads userChrome.css — plus `chrome/userChrome.css`, which hides Firefox's client-side minimise/maximise/close buttons so Hyprland's border and rounding are the only window decoration, as on every other window, and sets the toolbar font to 16px (`:root { font-size }`; 18px until 2026-12-19). Hiding the buttons is deliberately Firefox-only: Firefox takes them from GTK's `gtk-decoration-layout` (gsettings `org.gnome.desktop.wm.preferences button-layout`), and changing that would strip them from every GTK app and the GNOME session too. **The font size has to be CSS**: `ui.textScaleFactor` scales the toolbar's boxes and icons but barely its text (measured on Firefox 159, 100 → 160 left the address-bar text almost unchanged), `browser.display.os-zoom-behavior = 0` drops that scaling from the toolbar too, and the `ui.font.*.size` prefs do nothing. It also runs `setDefaultZoom`, 140% (150% until 2026-12-19) via `content-prefs.sqlite` (the mechanism Firefox's own Zoom UI actually reads — a pref like `layout.css.devPixelsPerPx` changes rendering density but never shows up in the Zoom menu). Needs Firefox fully closed to write safely; skips with a warning otherwise and retries next run. **Dropping a pref from a `user.js` never resets it**: Firefox has already copied it into `prefs.js`, so removing a customisation means deleting its line from `prefs.js` with Firefox closed.
- **Brightness follows the focused monitor** (`linux/scripts/brightness.sh`, linked to `~/.config/brightness.sh`; `up`/`down` for the keys, `set <percent>` for the quick-settings slider, `refresh` for the bar): the laptop panel goes through brightnessctl and the bar reads its level from sysfs; an external monitor goes through DDC/CI with `ddcutil setvcp 10` over the DisplayPort AUX channel, so in clamshell mode the keys and the slider reach the Dell rather than a disabled panel. A DDC monitor has no level file to read, so the script keeps one: it asks the monitor once (`getvcp 10`, ~0.4 s), writes absolute values from then on so cache and monitor agree, and publishes `<output> <percent>` to `$XDG_RUNTIME_DIR/initd-brightness/level`, which the bar reads (`externalBrightness()` in `bar-logic.mjs`) for the slider and the OSD pill; the bar runs `refresh` on a monitor focus change and when quick settings open, and never polls DDC. The connector's i2c bus comes from `ddcutil detect --brief` (~1 s) and is cached beside it; both caches drop on a failed write. A write takes ~0.35 s and the keys repeat every 33 ms, so a key press that lands mid-write is dropped (`flock -n`) while a slider `set` waits its turn. Only the keys ping `refreshBrightness`, so only they raise the pill. The `ddcutil` package's udev rule grants the seat user the i2c devices (`uaccess`) on device add, so a fresh install would wait for the next boot; `linux/setup.sh:grant_i2c_access` re-triggers the add once when the devices are still root-only. `ddcutil getvcp D6` reads the Dell's power mode and is the first diagnostic for a monitor that stays dark after display sleep.
- **Night light** (`linux/scripts/night-light-toggle.mjs`, units under `linux/configs/systemd/user/night-light*`): uses Hyprland's native `hyprsunset` (`hyprland-ctm-control-v1`, replacing `gammastep` whose `wlr-gamma-control` KMS LUT conflicted with `cm = "edid"` and flickered). On Wayland the CTM resets when `hyprsunset` exits, so it runs as the `night-light.service` user unit (constant 4500 K) while warm is active — nothing runs while off — and *the unit being active is the state* (no state file). The script has four modes: `toggle` (the `$mod+SHIFT+n` keybind and quick settings tile), `on`/`off`, and `auto`, which applies the schedule — warm from 19:00 to 07:00 — and is idempotent. `night-light-schedule.timer` fires `auto` at both boundaries (`Persistent=true`, so a boundary slept through fires on wake), and `night-light-schedule.service` is also `WantedBy=graphical-session.target`, so a login inside the warm window comes up warm with no hyprland.lua change; `linux/setup.sh:enable_night_light_schedule` enables both. A manual toggle between boundaries stands until the next one. `night-light.service` carries `ConditionEnvironment=XDG_CURRENT_DESKTOP=Hyprland` so GNOME sessions silently skip it. Every path ends with `qs ipc call bar refreshNightLight`, and `nightLightStateProcess` in `shell.qml` runs `pgrep -x hyprsunset` on that call and on the 5-minute fallback timer. `NIGHT_LIGHT_HOUR` overrides the clock for testing `auto`.
- **Special-case paths**: `~/.gtkrc-2.0`, `~/.icons/default/index.theme`, and Firefox profile files (dynamic profile path) live outside `~/.config/` and are linked directly rather than via the JSON link manifests.
- **Theme fonts/cursors**: Fedora has no `fonts-ubuntu` or DMZ-cursor package, so `apply_gsettings_theme` uses Inter (`Inter 11` UI / `Inter 12` document, from the `rsms-inter-fonts` package) with `FiraCode Nerd Font 11` for monospace, and the Breeze cursor (`breeze_cursors`, from `breeze-cursor-theme`) when installed, else the always-present `Adwaita` — `hyprland.lua` probes `/usr/share/icons/breeze_cursors` in Lua for `XCURSOR_THEME`, `setup.sh` makes the same choice for the gsetting, and `~/.icons/default` inherits `breeze_cursors,Adwaita`, so a missing package never leaves the session without a cursor. Cursor size is 24, kept in sync with `hl.env("XCURSOR_SIZE", ...)` in `hyprland.lua` — the gsetting only reaches GTK apps, the env var is what Hyprland itself draws. `apply_gsettings_keyboard` likewise mirrors `ctrl:nocaps` and the key-repeat rate into GNOME so both sessions feel the same. **Qt apps follow the GTK theme the way Omarchy 4 does it**: `hyprland.lua` sets `QT_QPA_PLATFORMTHEME=gtk3` (Qt's own `libqgtk3.so` from `qt6-qtbase-gui`, which hands Fusion the GTK palette) and exports it to D-Bus/systemd activation alongside the other session vars; Kvantum was deliberately not used, since it never tracks the GTK theme (Omarchy removed it for that reason). **App and terminal windows stay opaque with no blur, while Quickshell layers use macOS 27 Liquid Glass**: `decoration.active_opacity`/`inactive_opacity` stay 1.0, `no-blur-apps` and `terminal-opaque` keep full-screen FP16 blur off windows (kitty and Ghostty stay opaque black `#000000` on both platforms), and only Quickshell (`GlassSurface.qml`), rofi, and dunst blur via battle-tested 2-pass `kawase` (`xray = true`). Control Center's live Liquid Glass slider (`QuickSettings.qml`, `glass-state.mjs`) scales Quickshell translucency/specular highlights and Hyprland's `kawase` size/vibrancy (`hyprctl eval`) and persists `~/.local/state/initd/glass.{json,lua}`. `linux/configs/gtk-4.0/gtk.css` and `linux/configs/gtk-3.0/gtk.css` harmonize GTK4/libadwaita, GTK3, and Qt6 (`QT_QPA_PLATFORMTHEME=gtk3`) with Quickshell's obsidian palette and translucent glass popovers (read at app launch, not live).
- **Monitors**: `hyprmoncfg` owns monitor profiles, workspace assignments, hotplug, and lid changes. Its generated `hyprmoncfg-monitors.lua` is loaded by a guarded `dofile` that hyprmoncfg 1.17+ writes and maintains itself at the end of `hyprland.lua` (after everything else, so nothing can override the applied layout; it tolerates the file not existing yet); profiles are versioned under `linux/configs/hyprmoncfg/`. See `docs/linux-monitors.md`.

### Reference docs

- `docs/bash-primer.md` — repo-specific Bash patterns
- `docs/fish.md` — fish/bash/zsh syntax comparison
- `docs/nvim.md` — Neovim plugin setup and Lazy.nvim usage, and why settings are the way they are
- `docs/terminals.md` — kitty and Ghostty: files, fonts, opacity, speed, and why each window is its own process
- `docs/mise.md` — mise tool management
- `docs/colima.md` — Colima (Docker without Docker Desktop) setup and daily use
- `docs/git-branching-conflicts.md` — Git branching and conflict resolution
- `docs/hyprland.md` — why `hyprland.lua` is the way it is: autostart, Alt+Tab, what it avoids drawing, text and cursor
- `docs/linux-monitors.md` — monitor hotplug/lid switching, manual per-monitor overrides, per-monitor scale, and the register of display shims (HYPRLAND_NO_RT, the session-target service, the fixed monitor rules) with the condition for removing each
- `docs/tmux-nvim.md` — tmux and Neovim workspace concepts
- `docs/tmux-sessions.md` — tmux session/window/pane workflow and keybindings
- `docs/remote-dev-box.md` — the exe.dev dev box (`ssh dev`): how it fits together, setting up a new personal machine, rebuilding the VM
