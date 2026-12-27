#!/usr/bin/env bash
set -euo pipefail

# macOS platform bootstrap & updater. Invoked by bootstrap.sh / update.sh for
# `macos`, or directly (`macos/bootstrap.sh [--update]`).
# Anything macOS-specific stays inside this directory.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"
SHARED_DIR="${ROOT_DIR}/shared"

BREWFILE="${MACOS_DIR}/Brewfile"

# Exported so link.mjs reuses the same timestamped folder.
export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

brewfile_tmp=""

usage() {
  cat <<EOF
Usage: ${0##*/} [--update]

Bootstrap or update macOS (Apple Silicon) tools, links, hooks, and defaults.

Options:
  --update    Update Homebrew, mise tools, links, hooks, and plugins only.
  -h, --help  Show this help.
EOF
}

ensure_supported_platform() {
  if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    log_error "macOS bootstrap requires Apple Silicon in a native arm64 shell (Homebrew at /opt/homebrew)."
    exit 1
  fi
}

ensure_xcode_clt() {
  local clt_path
  clt_path="$(xcode-select -p 2>/dev/null || true)"
  if [[ -n "${clt_path}" && -d "${clt_path}" ]]; then
    log_success "Xcode Command Line Tools already installed."
    return
  fi

  log_warn "Xcode Command Line Tools are required. Launching installer..."
  xcode-select --install || true
  log_info "Finish the Xcode Command Line Tools install, then re-run bootstrap.sh"
  exit 1
}

ensure_homebrew_env() {
  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log_error "Homebrew is required at the Apple Silicon prefix /opt/homebrew. Run macos/bootstrap.sh first."
    exit 1
  fi
  eval "$(/opt/homebrew/bin/brew shellenv bash)"
}

ensure_homebrew() {
  if [[ -x /opt/homebrew/bin/brew ]]; then
    log_success "Homebrew already installed."
  else
    require_command curl "to install Homebrew"
    log "Homebrew not found. Installing..."
    # NONINTERACTIVE=1 probes sudo with `sudo -n`, which fails without a cached
    # credential even for admins. Prime sudo first so the installer sails through.
    sudo -v || { log_error "Need admin (sudo) access to install Homebrew."; exit 1; }
    local installer
    installer="$(curl -fsSL --max-time 60 https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    NONINTERACTIVE=1 /bin/bash -c "${installer}"
  fi

  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log_error "Homebrew was not found at the Apple Silicon prefix /opt/homebrew after installation."
    exit 1
  fi

  eval "$(/opt/homebrew/bin/brew shellenv bash)"
}

# Drop a cask from the disposable Brewfile copy when its app already lives
# outside Homebrew, so brew bundle doesn't fail trying to overwrite it.
strip_cask_if_app_exists() {
  local cask="$1" app="$2"

  if [[ -d "${app}" ]] && ! brew list --cask "${cask}" >/dev/null 2>&1; then
    log_warn "Skipping ${cask} cask: ${app} already exists outside Homebrew."
    local filter_status=0
    grep -Ev "^[[:space:]]*cask[[:space:]]+[\"']${cask}[\"'][[:space:]]*(,.*|#.*)?$" \
      "${brewfile_tmp}" > "${brewfile_tmp}.tmp" || filter_status=$?
    # grep returns 1 when the last entry was removed (valid empty Brewfile).
    if (( filter_status > 1 )); then return "${filter_status}"; fi
    mv "${brewfile_tmp}.tmp" "${brewfile_tmp}"
  fi
}

prepare_brewfile() {
  cp "${BREWFILE}" "${brewfile_tmp}"
  local entry cask app directory
  local applications_dir="${1:-/Applications}"
  for entry in '1password:1Password.app' 'betterdisplay:BetterDisplay.app' \
      'google-chrome:Google Chrome.app' 'firefox:Firefox.app' \
      'ghostty:Ghostty.app' 'kitty:kitty.app' 'iterm2:iTerm.app'; do
    cask="${entry%%:*}"
    app="${entry#*:}"
    for directory in "${applications_dir}" "${HOME}/Applications"; do
      strip_cask_if_app_exists "${cask}" "${directory}/${app}"
    done
  done
}

# Read saved login shell instead of $SHELL ($SHELL stays stale until a new terminal).
get_login_shell() {
  dscl . -read "/Users/$1" UserShell 2>/dev/null | awk '{print $2}' || true
}

set_login_shell() {
  sudo dscl . -create "/Users/$1" UserShell "$2" \
    || { log_error "Failed to set fish as default shell via dscl — check sudo access."; exit 1; }
}

ensure_fish() {
  ensure_fish_shell "after brew bundle"
}

apply_macos_defaults() {
  log "Setting key repeat defaults for terminal-first workflows."
  defaults write NSGlobalDomain ApplePressAndHoldEnabled -bool false
  defaults write NSGlobalDomain InitialKeyRepeat -int 15
  defaults write NSGlobalDomain KeyRepeat -int 2
  log_success "macOS defaults applied."

  # Suppress the "Last login" line printed by /usr/bin/login on new terminal sessions.
  touch "${HOME}/.hushlogin"
  log_success "Suppressed last-login message (~/.hushlogin)."
}

# Two settings the docker formula needs that Docker Desktop used to provide:
# credsStore=osxkeychain so `docker login` stores tokens in the Keychain, and
# cliPluginsExtraDirs so the CLI finds brew-installed plugins (docker compose).
ensure_docker_config() {
  require_command docker-credential-osxkeychain "after brew bundle"

  # Merges rather than overwrites, and reports its own result.
  run_node "${MACOS_DIR}/docker-config.mjs" \
    || { log_error "Failed to update ${HOME}/.docker/config.json"; exit 1; }
}

ensure_colima_service() {
  require_command colima "after brew bundle"

  # Homebrew refuses to manage services when it inherits TMUX, even though
  # launchd itself is independent of the terminal session. Strip only that
  # marker so bootstrap is safe to run from an existing tmux shell.
  if env -u TMUX brew services info colima --json 2>/dev/null | grep -qE '"running":[[:space:]]*true'; then
    log_success "colima login service already running."
    return
  fi

  # Hand ownership to brew services if colima was started manually: the launchd
  # job runs `colima start -f`, which exits immediately when an instance is
  # already up, and launchd would respawn it in a loop.
  if colima status >/dev/null 2>&1; then
    log "Stopping manually-started colima before enabling the login service."
    colima stop
  fi

  log "Enabling colima as a login service (brew services)."
  env -u TMUX brew services start colima \
    || { log_error "Failed to start colima via brew services — check /opt/homebrew/var/log/colima.log"; exit 1; }
}

# The shared SSH config names 1Password's agent as ~/.1password/agent.sock,
# where the Linux app puts it. The macOS app keeps it inside its sandboxed
# Group Container (a path with a space in it), so link it to the Linux one.
# Dangles harmlessly until Settings > Developer > Use the SSH agent is on.
# Personal machines only, by the same gate as sync_ssh_keys: the managed SSH
# config is linked on a personal profile alone, so a work Mac gets no link.
ensure_1password_agent_link() {
  local target="${HOME}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  local link="${HOME}/.1password/agent.sock"

  if [[ "$(readlink "${HOME}/.ssh/config" 2>/dev/null || true)" != "${SHARED_DIR}/configs/ssh/.ssh/config" ]]; then
    # If this machine switched off the personal profile, drop the socket link
    # we created so no personal 1Password glue stays behind on a work Mac.
    if [[ "$(readlink "${link}" 2>/dev/null || true)" == "${target}" ]]; then
      rm -f "${link}"
      log "Removed personal 1Password SSH agent socket link (${link})."
    fi
    return 0
  fi

  if [[ "$(readlink "${link}" 2>/dev/null || true)" == "${target}" ]]; then
    log_success "1Password SSH agent socket already linked."
    return
  fi

  if [[ -e "${link}" || -L "${link}" ]]; then
    log_warn "Leaving existing ${link} untouched (does not point at 1Password's Group Container socket)."
    return
  fi

  mkdir -p "${HOME}/.1password"
  chmod 700 "${HOME}/.1password"
  ln -s "${target}" "${link}"
  log_success "Linked 1Password's SSH agent socket to ${link}."
}

# Fonts that live in the repo (gitignored, machine-local — currently Berkeley
# Mono) must be COPIED into ~/Library/Fonts: macOS CoreText silently refuses
# to register fonts reached through a symlink. Idempotent.
ensure_local_fonts() {
  local src_dir="${SHARED_DIR}/fonts/berkeley-mono"
  local dst_dir="${HOME}/Library/Fonts"
  local src dst temporary copied=0

  if [[ ! -d "${src_dir}" ]]; then
    log "No machine-local fonts to install (${src_dir} absent) — skipping."
    return
  fi

  mkdir -p "${dst_dir}"

  for src in "${src_dir}"/*.otf; do
    [[ -e "${src}" ]] || continue
    dst="${dst_dir}/$(basename "${src}")"
    if [[ -L "${dst}" || ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
      # Replace old symlinks as well as stale copies. Writing directly to dst
      # would follow the symlink and leave CoreText unable to register it.
      temporary="$(mktemp "${dst_dir}/.initd-font.XXXXXX")"
      if ! cp "${src}" "${temporary}" || ! chmod 644 "${temporary}" \
          || ! mv -f "${temporary}" "${dst}"; then
        rm -f "${temporary}"
        log_error "Failed to install font: ${dst}"
        return 1
      fi
      copied=$((copied + 1))
    fi
  done

  if (( copied > 0 )); then
    log_success "Installed ${copied} font file(s) into ${dst_dir}."
  else
    log_success "Machine-local fonts already installed."
  fi
}

# macOS ships a 2009-era tmux-256color terminfo in /usr/share/terminfo that
# predates Smulx (undercurl). Compile Homebrew ncurses's entry into ~/.terminfo.
ensure_tmux_terminfo() {
  local ncurses_prefix infocmp tic
  ncurses_prefix="$(brew --prefix ncurses 2>/dev/null)" || ncurses_prefix=""
  infocmp="${ncurses_prefix}/bin/infocmp"
  tic="${ncurses_prefix}/bin/tic"

  if [[ ! -x "${infocmp}" || ! -x "${tic}" ]]; then
    log_warn "Homebrew ncurses not found; tmux-256color terminfo not updated (Neovim undercurl inside tmux will render as underline)."
    return
  fi

  if "${infocmp}" -x -A "${HOME}/.terminfo" tmux-256color 2>/dev/null | grep -q 'Smulx='; then
    log_success "tmux-256color terminfo already carries Smulx."
    return
  fi

  # Point infocmp at Homebrew ncurses's own terminfo database so a stale local
  # entry lacking Smulx is never read back and recompiled over itself.
  if "${infocmp}" -x -A "${ncurses_prefix}/share/terminfo" tmux-256color \
      | "${tic}" -x -o "${HOME}/.terminfo" - 2>/dev/null; then
    log_success "Compiled Homebrew ncurses's tmux-256color terminfo into ~/.terminfo."
  else
    log_warn "Failed to compile tmux-256color terminfo into ~/.terminfo."
  fi
}

# macOS scans a new binary the first time it runs (~4 s for Claude Code).
# Running it here moves that wait into update. `mise which`, not `mise exec
# claude-code@latest`: exec can resolve a different version and install it.
prescan_claude() {
  local claude_bin
  log "Running Claude Code once so macOS scans it now..."
  if ! claude_bin="$(mise -C "${ROOT_DIR}" which claude)" || ! "${claude_bin}" --version; then
    log_warn "Could not run Claude Code; its next launch may be slow while macOS scans it."
  fi
}

update_platform() {
  local from_bootstrap="${1:-0}"

  ensure_homebrew_env

  log "Updating Homebrew metadata..."
  brew update

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    brewfile_tmp="$(mktemp)"
    trap 'rm -f "${brewfile_tmp}" "${brewfile_tmp}.tmp"' EXIT
    prepare_brewfile

    log "Installing any new Brewfile entries..."
    # --no-upgrade: the brew upgrade below already upgrades everything once.
    brew bundle --no-upgrade --file "${brewfile_tmp}"
    rm -f "${brewfile_tmp}" "${brewfile_tmp}.tmp"
  fi

  log "Upgrading Homebrew formulae and casks..."
  brew upgrade

  log "Cleaning old Homebrew versions..."
  brew cleanup

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools macos --from-bootstrap
  else
    update_shared_tools macos
  fi

  prescan_claude

  # Report only: surfaces packages installed outside the Brewfile so the machine
  # and the curated list don't silently drift. Apply with `--force` by hand.
  log "Checking for packages the Brewfile doesn't own..."
  brew bundle cleanup --file "${BREWFILE}" || true

  log_success "Machine update complete."
}

main() {
  ensure_user_context
  ensure_supported_platform

  if [[ ! -f "${BREWFILE}" ]]; then
    log_error "Brewfile not found: ${BREWFILE}"
    exit 1
  fi

  brewfile_tmp="$(mktemp)" || { log_error "Failed to create temporary Brewfile."; exit 1; }
  trap 'rm -f "${brewfile_tmp}" "${brewfile_tmp}.tmp"' EXIT

  log_info "Backups for unmanaged configs will go under ${BACKUP_ROOT}"
  log_bootstrap_summary macos

  ensure_xcode_clt
  ensure_homebrew

  # Drop casks whose apps already exist outside Homebrew so brew bundle doesn't
  # fail trying to install into an already-occupied path.
  prepare_brewfile

  log "Installing Homebrew packages and casks..."
  # --no-upgrade: a re-run installs what is missing; upgrading is update's job.
  brew bundle --no-upgrade --file "${brewfile_tmp}"

  require_command mise "after brew bundle"

  # gh auth comes BEFORE the fonts sync so a fresh interactive bootstrap gets
  # the licensed fonts in this same run.
  log "Checking gh CLI authentication..."
  ensure_gh_auth

  log "Syncing licensed fonts from private repo..."
  sync_fonts

  # Before linking: ~/.ssh/config is linked only on a personal profile.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  link_managed_configs macos

  ensure_1password_agent_link

  # After linking: keys off the ~/.ssh/config link, so personal machines only.
  sync_ssh_keys

  ensure_mise_tools
  configure_agent_statuslines

  log "Installing licensed fonts into ~/Library/Fonts..."
  ensure_local_fonts

  log "Ensuring tmux-256color terminfo supports undercurl..."
  ensure_tmux_terminfo

  log "Ensuring fish shell is configured..."
  ensure_fish

  log "Applying macOS defaults..."
  apply_macos_defaults

  log "Configuring Docker CLI (credentials, plugins)..."
  ensure_docker_config

  log "Ensuring colima runs as a login service..."
  ensure_colima_service

  run_update macos

  echo
  log_success "initd finished for macOS (profile: $(initd_profile))."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_bootstrap_cli "$@"
fi
