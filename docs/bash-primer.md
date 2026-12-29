# Bash primer for initd

This repo uses Bash for the thin bootstrap entry points and imperative platform
hooks that sit alongside `mise bootstrap`. Keeping the entry points in Bash
means a fresh machine needs nothing beyond `curl` and `bash` before `mise`
takes over.

The goal is not "clever Bash". The goal is readable, defensive scripts that a
developer can follow like a checklist.

## Script map

| File | Purpose |
|---|---|
| `bootstrap.sh` | Dispatcher: execs `<platform>/bootstrap.sh` for `macos`, `linux` or `vm`, or detects the OS from `uname -s` when none is named. |
| `update.sh` | Updater dispatcher: delegates to `bootstrap.sh --update [macos\|linux\|vm]`. |
| `test.sh` | Runs platform + shared tests (or `test.sh all`). |
| `shared/lib/bootstrap.sh` | Logging, unified `mise bootstrap` / `--update` runner, and shared hooks (`gh-auth`, `fonts`, `ssh-keys`, `agent-statuslines`, `dotnet-prune`, `fisher`). |
| `macos/bootstrap.sh` | Thin macOS wrapper: Apple Silicon guard, `/opt/homebrew/bin` PATH prep, and post-update package prune check. |
| `macos/hooks.sh` | macOS-only hooks invoked by `config.macos.toml` (1Password socket, fonts copy, Docker config, terminfo, Claude prescan). |
| `linux/bootstrap.sh` | Thin Fedora wrapper: Fedora guard, and post-update full `dnf upgrade`/`autoremove` + firmware check. |
| `linux/hooks.sh` | Fedora/Hyprland hooks invoked by `config.linux.toml` (RPM Fusion/codecs, hyprmoncfg RPM, groups, i2c, fonts, wallpapers, daemons, firewall, user units, gsettings, firmware). |
| `vm/bootstrap.sh` | Thin Ubuntu VM wrapper: Ubuntu guard, pre-update `apt-get update`, and post-update full `apt-get upgrade`/`autoremove`. |
| `vm/hooks.sh` | Ubuntu VM hooks invoked by `config.vm.toml` (CA trust store guard, conditional Docker, GitHub SSH key, upstream `tmux-builds` release). |

## How to read a script

Start at `shared/lib/bootstrap.sh` (`run_mise_bootstrap` and `run_mise_update`),
which every platform wrapper calls via `dispatch_mise_bootstrap_cli`:

```bash
run_mise_bootstrap() {
  ensure_user_context
  declare -F ensure_supported_platform >/dev/null && ensure_supported_platform
  declare -F prepare_platform_env >/dev/null && prepare_platform_env
  ensure_mise_local
  ensure_mise_config_link
  env_set="$(resolve_env_set "${platform}" "${profile}")"
  mise -E "${env_set}" bootstrap --upgrade --force-dotfiles --prune-dotfiles --prompt-vars --yes --raw --save-env
}
```

Then read the declarative config for that platform under
`shared/configs/mise/.config/mise/config.<platform>.toml` and the hook functions
in `<platform>/hooks.sh`.

## Design rules used here

1. **Keep declarative state in `mise` configs.** Packages, repos/COPRs, `/etc`
   drop-ins, services, defaults, login shell, and static dotfiles live in
   `shared/configs/mise/.config/mise/config.<env>.toml`, composed via `[env_sets]`
   in `miserc.toml`.
2. **Keep imperative hooks small and idempotent.** Only steps that need dynamic
   discovery, hardware checks, or interactive auth belong in `<platform>/hooks.sh`.
3. **Do not delete user files.** `mise bootstrap --force-dotfiles` backs up
   unmanaged files under `~/.local/state/mise/dotfiles-backups/`; helper scripts
   move unmanaged paths to `~/.config/initd-backups/<timestamp>/`.
4. **Only prune links initd owns.** `mise bootstrap --prune-dotfiles` removes
   only unmodified symlinks deployed by deselected `[dotfile_groups]`.
5. **Test with temporary homes.** Platform tests run the real `mise` binary and
   sourced Bash hooks against disposable `$HOME` directories without touching
   your real home.

## Bash syntax used most often

### Script header

```bash
#!/usr/bin/env bash
set -euo pipefail
```

| Option | Meaning |
|---|---|
| `-e` | Exit immediately if any command fails. |
| `-u` | Treat unset variables as an error. |
| `pipefail` | A pipeline fails if any command in it fails (not just the last one). |

Note that `set -e` is disabled inside any function called before `||`, `&&`, or
inside `if`. Functions invoked that way (like `install_hyprmoncfg` and
`install_tmux`) explicitly guard every step with `|| return 1`.

### Finding the repo root

Most scripts compute the repo root from their own path so they work no matter
which directory you run them from:

```bash
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
```

`${BASH_SOURCE[0]}` is the path to the current script file. `dirname` gives its
folder. `cd …/.. && pwd` walks up one level and resolves the absolute path.

### Quoting variables

Always wrap variables in double quotes to prevent word-splitting on spaces:

```bash
ln -s "${source}" "${path}"   # correct
ln -s $source $path           # breaks if path contains spaces
```

### Traps for cleanup

`trap` runs a command when the script exits, even on error. Used to clean up
temp directories:

```bash
work="$(mktemp -d)"
trap '[[ -z "${work}" ]] || rm -rf "${work}"' EXIT
```

### Short-circuit operators

`&&` and `||` are used for one-line conditionals:

```bash
[[ -d "${font_dir}" ]] && log "Font directory exists"
command -v mise >/dev/null || { log_error "mise not found"; exit 1; }
```

## Logging

Use the shared helpers instead of raw `echo`:

```bash
log "Running mise bootstrap..."              # blue ==>  — general progress
log_info "Migrated legacy Git profile."      # cyan ::   — extra detail
log_success "mise config already linked."    # green OK  — step complete
log_warn "Backing up ${path} -> ${backup}"   # yellow !! — to stderr, non-fatal
log_error "mise not found."                  # red ERR   — to stderr, fatal
```

`log_warn` and `log_error` write to stderr so they appear even when stdout is
redirected.

## Testing strategy

### Behavior tests

```bash
./test.sh all
```

Platform tests (`tests/macos/bootstrap.test.mjs`, `tests/linux/linux-setup.test.mjs`,
`tests/vm/bootstrap.test.mjs`, `tests/shared/bootstrap-steps.test.mjs`) run real
`mise` commands in disposable `$HOME` directories to verify:

1. **Layered env sets** — `miserc.toml` loads the exact config stack per platform and profile
2. **Clean install & backups** — all managed dotfiles link cleanly and unmanaged files are backed up
3. **Git identity & pruning** — personal vs work profiles render `~/.config/git/local.gitconfig` and prune personal links without touching user files
4. **Hook behavior** — sourced Bash helpers are exercised with stubbed system tools

### Syntax check

After editing a script, verify there are no syntax errors:

```bash
for file in bootstrap.sh update.sh test.sh \
  shared/lib/bootstrap.sh \
  macos/bootstrap.sh macos/hooks.sh \
  linux/bootstrap.sh linux/hooks.sh linux/scripts/*.sh \
  linux/configs/networkmanager/90-initd-wifi-powersave \
  vm/bootstrap.sh vm/hooks.sh; do
  bash -n "$file" || exit
done
```

Run `bash -n` separately for each file: additional arguments to a single call
are script arguments, so Bash only checks the first file. Check the JavaScript
helpers with `node --check`.

## How to safely change these scripts

1. **To add a new managed config:** add it to `[dotfiles]` in the matching
   `config.<env>.toml` under `shared/configs/mise/.config/mise/`, then re-run
   `./test.sh`.
2. **To add a new package:** add it to `[bootstrap.packages]` in
   `config.macos.toml` (or run `mise bootstrap packages use brew:<pkg>`),
   `config.linux.toml` (`dnf:<pkg>`), or `config.vm.toml` (`apt:<pkg>`).
3. **Keep wrappers thin.** Put declarative machine state in `config.<env>.toml`
   and only genuinely imperative steps in `<platform>/hooks.sh`.
4. **Don't branch on OS inside `shared/`.** If shared code would need to, push
   the branch into the platform config or hook script instead.
5. **Run `./test.sh all`** after any bootstrap or hook change.
6. **Do not touch `shared/configs/nvim/`** unless the task explicitly asks for
   Neovim changes.
