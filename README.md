# initd

`initd` bootstraps a fresh development machine from one repo and one shell script. It supports **macOS**, **Fedora Workstation** Linux, and headless **Ubuntu VMs** (a remote dev box with the toolchain and no desktop) from the same codebase.

It owns both:

- **machine setup**: Homebrew (mac) / dnf (linux), apps, runtimes, OS defaults, Hyprland desktop
- **user config**: Neovim, Ghostty, Fish, tmux, Git, Hyprland/Quickshell/rofi/dunst, and other dotfiles via managed symlinks

## Layout

Runtime code lives in four directories: `shared/`, `macos/`, `linux/`, and `vm/`. Behavior tests live in `tests/`; documentation lives in `docs/`. The platform directories are decoupled — `rm -rf macos/`, `linux/` or `vm/` and the others keep working.

```text
initd/
├── bootstrap.sh                 # dispatcher: bootstrap.sh [macos|linux|vm]; detects the OS when none is named
├── update.sh                    # updater: update.sh [macos|linux|vm] -> bootstrap.sh --update
├── test.sh                      # runs platform + shared tests (or `test.sh all`)
├── tests/                       # behavior tests and isolated integration tests
├── docs/                        # configuration guides and testing conventions
├── shared/                      # cross-platform
│   ├── lib/                     # bootstrap.sh (logging, mise bootstrap runner, shared hooks:
│   │                            #   gh-auth, fonts, ssh-keys, agent-statuslines, dotnet-prune, fisher),
│   │                            #   json-file.mjs, agent-statuslines.mjs, dotnet-prune.mjs
│   └── configs/                 # colima, fish, git, ghostty, kitty, mise (miserc.toml + config.<env>.toml),
│                                #   nvim, starship, tmux
├── macos/                       # self-contained macOS bootstrap & hooks (driven by mise bootstrap)
│   ├── bootstrap.sh             # thin wrapper: installs mise, links ~/.config/mise, runs `mise bootstrap`
│   ├── hooks.sh                 # macOS-only mise hooks (1Password socket, fonts copy, terminfo, Claude prescan)
│   ├── docker-config.mjs        # credsStore + brew cli-plugins dir -> ~/.docker/config.json
│   └── configs/git/             # personal 1Password SSH commit signing (signing.gitconfig, allowed_signers)
├── linux/                       # self-contained Linux bootstrap & hooks (Fedora Workstation 44+, driven by mise bootstrap)
│   ├── bootstrap.sh             # thin wrapper: installs mise, links ~/.config/mise, runs `mise bootstrap` + autoremove/firmware
│   ├── hooks.sh                 # Fedora/Hyprland mise hooks (RPM Fusion/codecs, hyprmoncfg, groups, fonts, wallpapers, firewall, user units, gsettings)
│   ├── setup-apps.mjs           # Firefox profile/zoom, Brave launcher/profile, Ghostty launcher
│   ├── scripts/                 # live desktop session scripts invoked by hyprland.lua/Quickshell
│   └── configs/                 # hypr, hyprmoncfg, quickshell, rofi, dunst, fontconfig,
│                                #   systemd, gtk-3.0, gtk-4.0, ghostty, firefox, brave, /etc drop-ins
└── vm/                          # self-contained headless VM bootstrap & hooks (Ubuntu 24.04+, driven by mise bootstrap)
    ├── bootstrap.sh             # thin wrapper: installs mise, links ~/.config/mise, runs `mise bootstrap` + apt autoremove
    └── hooks.sh                 # Ubuntu VM mise hooks (CA trust store guard, conditional Docker, GitHub SSH key, upstream tmux-builds)
```

## Usage

```bash
git clone https://github.com/vishnukg/initd ~/.config/initd
bash ~/.config/initd/bootstrap.sh macos [personal|work]   # or: linux, vm
```

The dispatcher runs `<platform>/bootstrap.sh` for the platform you name, and refuses a
platform that doesn't match the OS (`macos` on Linux, say) before installing anything.
With no platform it picks `macos` on macOS and `linux` on Linux, so a headless VM
must always be named. Every platform wrapper installs `mise` via `mise.run` if
missing, links `~/.config/mise`, selects its env set (`macos-personal`/`macos-work`
on macOS; `linux-personal` on Fedora; `vm-personal` on Ubuntu VM — saved in
gitignored `miserc.local.toml`), and hands off to `mise bootstrap`, which:

- installs system packages (Homebrew bottles/casks on macOS without needing `brew` CLI, `dnf` + COPRs on Fedora, `apt` + PPAs/deb822 sources on Ubuntu)
- deploys `/etc` drop-ins and system services on Linux/VM, or Xcode CLT, keyboard defaults, and Colima's LaunchAgent on macOS
- links managed dotfiles into `$HOME` (backing up unmanaged files under `~/.local/state/mise/dotfiles-backups/` and pruning deselected groups)
- renders `~/.config/git/local.gitconfig` from `vars.git_email` (personal email on personal profiles; prompted with empty default on work profiles)
- sets Fish as the login shell and syncs Fisher plugins
- installs and upgrades shared runtimes and LSP tooling from `[tools]`

Re-running is safe and idempotent.

The macOS bootstrap targets **Apple Silicon**, with Homebrew at `/opt/homebrew`.
On a headless Ubuntu VM (e.g. an exe.dev box), name `vm` — with no platform, every
Linux host gets the Fedora desktop bootstrap:

```bash
git clone https://github.com/vishnukg/initd ~/.config/initd
bash ~/.config/initd/bootstrap.sh vm
```

## Common tasks

| Action | Command |
|---|---|
| Full bootstrap | `bash bootstrap.sh macos [personal\|work]` / `linux` / `vm` |
| Re-apply dotfiles | `mise dot apply --prune` |
| Preview bootstrap changes | `mise bootstrap plan` / `mise bootstrap --dry-run` |
| Switch macOS profile | `bash bootstrap.sh macos personal` / `work` |
| Set work Mac Git email | `mise vars git_email=<email> && mise dot apply` |
| Add a macOS brew formula/cask | `mise bootstrap packages use brew:<name>` / `brew-cask:<name>` |
| Update machine & tools | `sup` (Fish) or `bash update.sh [macos\|linux\|vm]` |
| Run platform + shared tests | `./test.sh [macos\|linux\|vm]` |
| Run the full regression suite | `./test.sh all` |

See [Testing](docs/testing.md) for test organization and conventions.

## Managed config mapping

Runtime paths in `$HOME` are symlinks back into this repo. Editing happens **inside `initd`**, not at the live paths.

### Universal CLI (all platforms: macOS, Linux, VM)

| Runtime path | Source |
|---|---|
| `~/.config/fish` | `shared/configs/fish/.config/fish` |
| `~/.config/mise` | `shared/configs/mise/.config/mise` |
| `~/.config/nvim` | `shared/configs/nvim/.config/nvim` |
| `~/.config/starship.toml` | `shared/configs/starship/.config/starship.toml` |
| `~/.config/tmux` | `shared/configs/tmux/.config/tmux` |
| `~/.gitconfig` | `shared/configs/git/gitconfig` (per-machine email via `local.gitconfig`) |

### Cross-platform desktop (macOS and Linux; never on the VM)

| Runtime path | Source |
|---|---|
| `~/.config/ghostty` | `shared/configs/ghostty/.config/ghostty` |
| `~/.config/kitty` | `shared/configs/kitty/.config/kitty` |
| `~/.ssh/config` | `shared/configs/ssh/.ssh/config` (exe.dev dev box; personal profile only) |
| `~/.config/ghostty-dev-box.conf` | `shared/configs/ghostty/dev-box.conf` (every Ghostty window runs `ssh dev`; personal profile only) |

### macOS-only

| Runtime path | Source |
|---|---|
| `~/.colima/_templates/default.yaml` | `shared/configs/colima/.colima/_templates/default.yaml` |
| `~/.config/git/signing.gitconfig` | `macos/configs/git/signing.gitconfig` (1Password SSH commit/tag signing; personal profile only) |

### Linux-only

| Runtime path | Source |
|---|---|
| `~/.config/hypr` | `linux/configs/hypr` |
| `~/.config/hyprmoncfg` | `linux/configs/hyprmoncfg` |
| `~/.config/quickshell` | `linux/configs/quickshell` |
| `~/.config/rofi` | `linux/configs/rofi` |
| `~/.config/dunst` | `linux/configs/dunst` |
| `~/.config/fontconfig` | `linux/configs/fontconfig` |
| `~/.config/gtk-3.0` | `linux/configs/gtk-3.0` |
| `~/.config/gtk-4.0` | `linux/configs/gtk-4.0` |
| `~/.config/systemd/user/initd-hyprland-session.service` | `linux/configs/systemd/user/initd-hyprland-session.service` |
| `~/.config/systemd/user/hyprmoncfgd.service.d` | `linux/configs/systemd/user/hyprmoncfgd.service.d` (Hyprland-only condition for the packaged daemon) |
| `~/.config/systemd/user/night-light.service`, `night-light-schedule.service`, `night-light-schedule.timer` | `linux/configs/systemd/user/` (hyprsunset as a unit; warm 19:00–07:00) |
| `~/.config/systemd/user/initd-quickshell.service`, `initd-wallpaper-rotate.service`, `initd-wallpaper-rotate.timer` | `linux/configs/systemd/user/` (the desktop shell; hourly wallpaper rotation) |
| `~/.local/share/applications/whatsapp.desktop` | `linux/configs/applications/whatsapp.desktop` |
| `~/.config/ghostty-linux.conf`, `~/.gtkrc-2.0`, `~/.icons/default/index.theme`, `~/.config/{night-light-toggle,audio-ports,screenshot,wallpaper}.mjs`, `~/.config/{idle,brightness}.sh` | `config.linux.toml` `[dotfiles]` |
| Firefox `user.js` and `chrome/userChrome.css` | linked into the dynamic Firefox profile by `linux/setup-apps.mjs` |

## Machine-local secrets

Gitignored paths — used if present, silently skipped if absent.

| Path | Purpose |
|---|---|
| `shared/configs/mise/.config/mise/*.local.toml` | Saved `[env_sets]` selection (`miserc.local.toml`, written by `--save-env`) and machine-local overrides (e.g. `config.work.local.toml`) |
| `~/.config/git/local.gitconfig` | Rendered by `mise` from `shared/configs/git/local.gitconfig.tera` and `vars.git_email` (`$MISE_STATE_DIR/vars.toml`) — git refuses to commit without it |
| `shared/configs/fish/.config/fish/local.env.fish` | Machine-specific environment variables, loaded by every Fish shell; set `INITD_TMUX_AUTO_ATTACH=0` here to opt out of tmux |
| `shared/configs/fish/.config/fish/local.fish` | Interactive-only aliases and preferences |
| `shared/fonts/` | Clone of the PRIVATE `vishnukg/fonts` repo (Berkeley Mono — paid, per-user licensed, so a public repo can't carry the OTFs). Synced by `shared/lib/bootstrap.sh fonts`, which warns and skips without `gh` auth |

## Backups

If a managed dotfile path already exists and isn't an initd symlink, `mise dotfiles` backs it up under `~/.local/state/mise/dotfiles-backups/` before taking ownership. Helper scripts (`ensure_mise_config_link` and `linux/setup-apps.mjs`) back up unmanaged files to `~/.config/initd-backups/<timestamp>/<original-path>`. Nothing is deleted.

## Line endings

`.gitattributes` enforces LF for `*.sh`, `*.fish`, `*.conf`, `*.ini`, etc. so commits from any host (including Windows) land as LF — the only line-ending bash and `/etc/`-style configs accept on macOS/Linux.

## Platform specifics (`mise bootstrap`)

All three platforms are declared across layered mise config files under
`shared/configs/mise/.config/mise/` and selected via `[env_sets]` in `miserc.toml`:
`macos-personal`, `macos-work`, `linux-personal`, and `vm-personal` (only macOS
has a work profile). The chosen set is saved to the gitignored `miserc.local.toml`
(`--save-env`), so subsequent `mise` and `update.sh` runs reuse it automatically.

- **Git identity (all platforms):** personal env sets set
  `vars.git_email = "vishnukg@gmail.com"`; work env sets prompt
  (`--prompt-vars`) with an empty default and store the answer in
  `$MISE_STATE_DIR/vars.toml`, rendering `~/.config/git/local.gitconfig` from
  `shared/configs/git/local.gitconfig.tera`.

### macOS (`config.macos.toml`, `config.macos-personal.toml`, `macos/hooks.sh`)

- **Zero `brew` CLI needed:** `mise` pours Homebrew bottles and installs casks
  directly into `/opt/homebrew` and `/Applications`. `config.macos.toml` sets
  `[bootstrap.brew] adopt = true` so existing `/Applications/*.app` bundles on
  personal Macs are adopted cleanly, while `config.work.toml` sets `skip = true`
  on `brew-cask:google-chrome`
  for MDM-managed work Macs (add per-machine skips in gitignored
  `config.work.local.toml`).
- **Adding/pruning packages:** run `mise bootstrap packages use brew:<name>`
  (or `brew-cask:<name>`) and check drift with
  `mise bootstrap packages prune --dry-run`.
- **Docker via Colima (no Docker Desktop):** `config.macos.toml` installs
  `colima`, `docker`, `docker-buildx`, `docker-compose`, and
  `docker-credential-helper`, links `~/.colima/_templates/default.yaml`, manages
  Colima as a LaunchAgent (`dev.mise.colima`), and runs `macos/docker-config.mjs`
  for Keychain credentials and brew CLI plugins. See `docs/colima.md`.
- **Remaining macOS hooks (`macos/hooks.sh`):** 1Password's Group Container
  socket link (dangles until the agent is enabled), copying optional private
  Berkeley Mono OTFs into `~/Library/Fonts` (CoreText rejects symlinked fonts),
  compiling Homebrew ncurses's `tmux-256color` terminfo (`Smulx` undercurl), and
  pre-scanning Claude Code after upgrades.

### Linux (`config.linux.toml`, `linux/hooks.sh`, `linux/setup-apps.mjs`)

- **Declarative packages, COPRs, repos, and `/etc` drop-ins (`config.linux.toml`):**
  enables the `sdegler/hyprland` and `scottames/ghostty` COPRs, deploys
  `/etc/dnf/libdnf5.conf.d/90-initd.conf` (`max_parallel_downloads=10`,
  `install_weak_deps=False`) plus the `docker-ce`, `1password`, and
  `brave-browser` RPM repos pre-packages, installs the full Hyprland/dev dnf
  package list (`@c-development`, EasyEffects + LV2 plugins, codecs, etc. —
  Neovim is omitted so mise owns it), deploys all `/etc` drop-ins (ZRAM,
  sysctl/BBR, journald cap, logind lid-switch, USB wakeup & Wi-Fi power-save
  udev/NM rules, dracut Bluetooth) with `on_change` reloads, enables
  `docker.socket` (disabling `docker.service` without stopping running
  containers), sets `/usr/bin/fish` as login shell, and links all Linux desktop
  dotfiles and session scripts.
- **Imperative Linux hooks (`linux/hooks.sh` & `linux/setup-apps.mjs`):**
  Docker package conflict check, GitHub CLI RPM repo, RPM Fusion + conditional
  Intel `intel-media-driver` (`ensure_video_codecs` — restart Firefox afterward
  and check `vainfo` / `about:support`), upstream checksum-verified
  `hyprmoncfg` release RPM, `docker`/`video` groups, `ddcutil` i2c udev trigger,
  Berkeley Mono & Nerd Fonts, MoreWaita icons, `vishnukg/wallpapers` sync,
  disabling optional unused daemons (`ModemManager`, `abrt*`, `rsyslog`,
  `packagekit`, `NetworkManager-wait-online`, `stratisd`, `switcheroo-control`,
  `mdmonitor`/`raid-check`, `atd`), closing the `firewalld` default zone above
  1024 except mDNS and AirPlay, masking/enabling desktop user units, GTK/cursor/
  keyboard/blueman `gsettings`, `fwupdmgr` firmware updates (`update.sh`), and
  Firefox/Brave/Ghostty setup (`linux/setup-apps.mjs`).

### Headless Ubuntu VM (`config.vm.toml`, `vm/hooks.sh`)

- **Declarative apt & security updates (`config.vm.toml`):** configures apt
  (`APT::Install-Recommends "false"`, `DPkg::Lock::Timeout "300"`), adds the
  `fish-shell/release-4` PPA and pinned `github-cli` deb822 apt source, installs
  CLI tools and build deps (never desktop configs or fonts), enables unattended
  security updates (`zz-initd-security-updates` + unmasked `apt-daily*` and
  `unattended-upgrades` units), and sets `/usr/bin/fish` as login shell.
- **Imperative VM hooks (`vm/hooks.sh`):** CA trust store check (blocks
  compromised roots), conditional Docker install (skipped when `exeuntu` already
  ships Docker), per-box GitHub SSH key + verified host key + temporary
  `admin:public_key` scope cleanup, and checksum-verified upstream `tmux-builds`
  release installed into `~/.local/bin` (ahead of Ubuntu's 3.4 without mise shim
  overhead).

## Adding a managed config

1. Universal CLI (all platforms including VM): drop the source under `shared/configs/<name>/`, add an entry to `[dotfiles]` in `shared/configs/mise/.config/mise/config.toml`.
2. Cross-platform desktop (macOS & Linux): drop under `shared/configs/<name>/`, add an entry to `config.desktop.toml` (or `config.desktop-personal.toml` for personal-only).
3. macOS-only: drop under `macos/configs/<name>/`, add an entry to `config.macos.toml` (or `config.macos-personal.toml` for personal-only).
4. Linux-only: drop under `linux/configs/<name>/`, add an entry to `config.linux.toml`.

Then re-run `./test.sh`.

## Reference docs

- `docs/bash-primer.md` — repo-specific Bash patterns
- `docs/javascript.md` — JavaScript helpers, tmux update flow, and efficiency boundaries
- `docs/config-review.md` — dated validation results and remaining platform checks
- `docs/fish.md` — fish/bash/zsh syntax comparison
- `docs/nvim.md` — Neovim setup with Lazy.nvim
- `docs/mise.md` — mise tool management
- `docs/colima.md` — Colima (Docker without Docker Desktop) setup and daily use
- `docs/hyprland.md` — the Hyprland config: autostart, Alt+Tab, what it avoids drawing
- `docs/linux-monitors.md` — monitor hotplug/lid switching, per-monitor scale and overrides
- `docs/git-branching-conflicts.md` — Git branching and conflict resolution
- `docs/tmux-nvim.md` — tmux and Neovim workspace concepts
- `docs/terminals.md` — kitty and Ghostty: files, fonts, opacity and speed
- `docs/tmux-sessions.md` — tmux session/window/pane workflow and keybindings
- `docs/remote-dev-box.md` — the exe.dev dev box (`ssh dev`): setup on a new personal machine, rebuilding the VM
