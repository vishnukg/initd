# Bash primer for initd

This repo uses Bash because setup is mostly command orchestration: Homebrew,
Git, mise, and macOS defaults. Keeping the entry points in Bash
means a fresh machine does not need Node, Go, or a build step before bootstrap
can run.

The goal is not "clever Bash". The goal is readable, defensive scripts that a
developer can follow like a checklist.

## Script map

| File | Purpose |
|---|---|
| `bootstrap.sh` | Dispatcher: execs `<platform>/bootstrap.sh` for `macos`, `linux` or `vm`, or detects the OS from `uname -s` when none is named. |
| `update.sh` | Updater dispatcher: delegates to `bootstrap.sh --update [macos\|linux\|vm]`. |
| `test.sh` | Runs platform + shared tests (or `test.sh all`). |
| `macos/bootstrap.sh` | Thin macOS wrapper: installs mise, links `~/.config/mise`, selects `macos-personal`/`macos-work`, runs `mise bootstrap`. |
| `macos/hooks.sh` | macOS-only hooks invoked by `config.macos.toml` (1Password socket, fonts copy, Colima handoff, Docker config, terminfo, Claude prescan). |
| `linux/bootstrap.sh` | Fedora bootstrap & `--update`: dnf packages (+ COPRs) → gh/1Password/Brave/Docker/mise → links → mise → hooks → `linux/setup.sh` → fish. |
| `vm/bootstrap.sh` | Headless Ubuntu VM bootstrap & `--update`: apt packages → trust store/security updates → fish 4/Docker/gh/mise → links → mise → hooks → tmux → fish. |
| `linux/setup.sh` | Linux system tweaks (fonts, `/etc` drop-ins, gsettings, user units, and `linux/setup-apps.mjs`). |
| `shared/lib/bootstrap.sh` | Logging, profile summary, and OS-agnostic helpers shared by all platforms. |
| `shared/lib/link.mjs` | Managed symlink installer, `--cleanup`, backups, and JSON manifest loader (Linux/VM). |
| `shared/lib/git-profile.mjs` | Set the Git identity on Linux/VM (macOS uses `mise vars`). |
| `shared/links.json` | Universal CLI + cross-platform desktop symlink manifest (Linux/VM). |
| `<platform>/links.json` | Platform-only symlink manifest and retirement rules (`linux/` and `vm/`). |
| `tests/shared/install.test.mjs` | Behavior tests for installation, backups, cleanup, and Git profiles. |

## How to read a script

Start at `main`, which is always at the bottom. The platform scripts are written
so `main` reads like a plain-English checklist. For example,
`macos/bootstrap.sh` wraps `mise bootstrap`:

```bash
bootstrap_macos() {
  ensure_user_context
  ensure_supported_platform
  ensure_mise
  ensure_mise_config_link
  env_set="$(resolve_env_set "${profile}")"
  mise -E "${env_set}" bootstrap --upgrade --force-dotfiles --prune-dotfiles --prompt-vars --yes --raw --save-env
}
```

If you only want to understand what the script does, read `main` first. Then
open the helper function whose name matches the step you care about.

## Design rules used here

1. **Keep policy data in declarative JSON per scope.** `shared/links.json` defines
   universal CLI and cross-platform desktop links; each `<platform>/links.json`
   adds its OS-only entries and retirement rules.
2. **Keep filesystem mechanics in one place.** `shared/lib/link.mjs` owns
   `pathStat`, `pointsTo`, `backupPath`, `installLink`, `removeLink`, and manifest resolution.
3. **Do not delete user files.** Existing unmanaged files are moved to
   `~/.config/initd-backups/<timestamp>/` before initd takes ownership.
4. **Only remove links initd owns.** Cleanup checks where each symlink points
   before removing it.
5. **Test with temporary homes.** The behavior tests exercise install, backup,
   cleanup, and Git profile switching without touching your real `$HOME`.

## The `links.json` manifests

`shared/links.json` declares universal CLI (`"cli"`) and cross-platform desktop
(`"desktop"`) symlinks, while each `<platform>/links.json` sets `"desktop": true|false`
and lists platform-only `"links"` and `"retire"` entries. `shared/lib/link.mjs`
reads both JSON files directly without spawning Bash.

**Adding a new managed config:** add one entry to the appropriate `links.json`
(`shared/links.json` for CLI or desktop-shared, `<platform>/links.json` for OS-only)
and re-run `node --test tests/shared/install.test.mjs`.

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

### Filesystem work

Bash still uses `[[ -f path ]]` and `[[ -d path ]]` for simple checks.
Installation and backup operations live in `shared/lib/link.mjs`; its
`pathStat` handles broken symlinks and propagates filesystem errors.
`installLink` backs up unmanaged paths, and `removeLink` verifies ownership
before deleting. See [JavaScript in initd](javascript.md) for those helpers.

### Argument parsing

Scripts parse their arguments with a `while` loop and `case`:

```bash
while (($#)); do      # while there are arguments left
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; return ;;
    *) log_error "Unknown argument: $1"; exit 1 ;;
  esac
  shift               # drop $1, move remaining args left
done
```

### Traps for cleanup

`trap` runs a command when the script exits, even on error. Used to clean up
temp files:

```bash
work_brewfile="$(mktemp)"
trap 'rm -f "${work_brewfile}"' EXIT
```

### Short-circuit operators

`&&` and `||` are used for one-line conditionals:

```bash
[[ -d "${font_dir}" ]] && log "Font directory exists"
command -v brew >/dev/null || { log_error "brew not found"; exit 1; }
```

## Logging

Use the shared helpers instead of raw `echo`:

```bash
log "Linking managed config paths..."        # blue ==>  — general progress
log_info "Dry run mode enabled."             # cyan ::   — extra detail
log_success "Managed symlinks verified."     # green OK  — step complete
log_warn "Backing up ${path} -> ${backup}"  # yellow !! — to stderr, non-fatal
log_error "brew not found."                 # red ERR   — to stderr, fatal
```

`log_warn` and `log_error` write to stderr so they appear even when stdout is
redirected.

## Backups and safety

If initd finds a real file or unrelated symlink where it needs to install a
managed link, it moves it to a timestamped backup directory first:

```js
backupPath(file, { home, backupRoot });
```

`backupPath` in `shared/lib/link.mjs` keeps the home-relative path under one shared `BACKUP_ROOT` so
all backups from a single bootstrap run are grouped in one folder. For example:

```text
~/.config/fish  ->  ~/.config/initd-backups/20260509120000/.config/fish
```

Callers pass `backupRoot` explicitly; the platform bootstrap exports
`BACKUP_ROOT` to group its helpers' backups. Paths outside HOME use an
`external/` subtree, keeping every backup beneath the chosen backup root.

## Testing strategy

### Behavior tests

```bash
node --test tests/shared/install.test.mjs
```

This is the most important test. It creates temporary `$HOME` directories and
checks the four core behaviors:

1. **Clean install** — all managed paths are symlinked on a fresh home
2. **Backup of unmanaged configs** — existing user files are moved to the backup dir
3. **Git identity** — personal and work each write their email into `local.gitconfig` without touching the linked base config, which carries no email
4. **Cleanup** — only initd-owned symlinks are removed; unrelated symlinks and real files are left alone

These behave like integration tests, which is the right choice for setup scripts
because the risky thing is filesystem state, not individual functions.

### Syntax check

After editing a script, verify there are no syntax errors:

```bash
for file in bootstrap.sh update.sh test.sh \
  shared/lib/bootstrap.sh \
  macos/bootstrap.sh macos/hooks.sh \
  linux/bootstrap.sh linux/setup.sh linux/scripts/*.sh \
  vm/bootstrap.sh; do
  bash -n "$file" || exit
done
```

Run `bash -n` separately for each file: additional arguments to a single call
are script arguments, so Bash only checks the first file. Check the JavaScript
helpers with `node --check`.

## How to safely change these scripts

1. **To add a new managed config:** add it to the appropriate `config.<env>.toml`
   under `shared/configs/mise/.config/mise/` (macOS) and `links.json` (Linux/VM),
   then re-run `./test.sh`.
2. **To add a new macOS Homebrew package:** run
   `mise bootstrap packages use brew:<package>` (or `brew-cask:<package>`).
3. **To add a new dnf package:** append it to `linux/packages.txt`, then re-run
   `linux/bootstrap.sh`.
4. **Keep `main` readable as a checklist.** Put filesystem logic in
   `shared/lib/link.mjs` and path knowledge in the `links.json` files.
5. **Don't branch on OS inside `shared/`.** If shared code would need to, push
   the branch into the platform bootstrap script instead.
6. **Run the behavior tests** after any filesystem-related change.
7. **Do not touch `shared/configs/nvim/`** unless the task explicitly asks for
   Neovim changes.
