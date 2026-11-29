#!/usr/bin/env bash
set -euo pipefail

# macOS platform bootstrap. Invoked by the top-level dispatcher for `macos`,
# or on macOS when no platform is named.
# Anything macOS-specific stays inside this directory.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"
SHARED_DIR="${ROOT_DIR}/shared"

BREWFILE="${MACOS_DIR}/Brewfile"

# Exported so shared/lib/link.sh reuses the same timestamped folder.
export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/logging.sh"
# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/profile.sh"
# shellcheck disable=SC1091
source "${MACOS_DIR}/brewfile.sh"

brewfile_tmp=""

# node comes only from mise, and `mise exec` installs it on demand for the steps
# that run before `mise install`. Name the tool: once ~/.config/mise is linked, a
# bare `mise exec --` installs every missing tool in the global config first, so
# the first node step would silently become the whole toolchain install.
run_node() {
  mise -C "${ROOT_DIR}" exec node@lts -- node "$@"
}

ensure_user_context() {
  if [[ "${EUID}" == "0" ]]; then
    log_error "Do not run bootstrap with sudo. It manages files and login shell settings for your normal user."
    exit 1
  fi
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

ensure_homebrew() {
  if [[ -x /opt/homebrew/bin/brew ]]; then
    log_success "Homebrew already installed."
  else
    require_command curl "to install Homebrew"
    log "Homebrew not found. Installing..."
    # NONINTERACTIVE=1 makes the installer probe sudo with `sudo -n`, which never
    # prompts — so on a fresh machine with no cached credential it fails with a
    # misleading "Need sudo access … needs to be an Administrator" even for admins.
    # Prime (and cache) the credential first so the installer sails through.
    sudo -v || { log_error "Need admin (sudo) access to install Homebrew."; exit 1; }
    local installer
    installer="$(curl -fsSL --max-time 60 https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    NONINTERACTIVE=1 /bin/bash -c "${installer}"
  fi

  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log_error "Homebrew was not found at the Apple Silicon prefix /opt/homebrew after installation."
    exit 1
  fi

  eval "$(/opt/homebrew/bin/brew shellenv)"
}

ensure_fish() {
  require_command fish "after brew bundle"

  local fish_path
  fish_path="$(command -v fish)"
  local account_name="${USER:-$(id -un)}"

  if ! grep -qxF "${fish_path}" /etc/shells; then
    log "Adding ${fish_path} to /etc/shells."
    printf '%s\n' "${fish_path}" | sudo tee -a /etc/shells > /dev/null \
      || { log_error "Failed to add fish to /etc/shells — check sudo access."; exit 1; }
  else
    log_success "fish already in /etc/shells."
  fi

  # Read the saved login shell instead of $SHELL — $SHELL stays stale until the
  # user opens a new terminal, which would re-prompt for sudo on repeated runs.
  local login_shell
  login_shell="$(dscl . -read "/Users/${account_name}" UserShell 2>/dev/null | awk '{print $2}' || true)"

  if [[ "${login_shell}" != "${fish_path}" ]]; then
    log "Setting fish as default shell for ${account_name}."
    sudo dscl . -create "/Users/${account_name}" UserShell "${fish_path}" \
      || { log_error "Failed to set fish as default shell via dscl — check sudo access."; exit 1; }
  else
    log_success "fish is already the default shell."
  fi

  # stdin is /dev/null because fisher reads plugin names from any non-tty stdin
  # and waits for EOF: a piped or scripted bootstrap would hang here forever.
  log "Syncing fisher plugins..."
  GITHUB_TOKEN="$(gh auth token --hostname github.com 2>/dev/null || true)" fish -c "
    if not functions -q fisher
      curl -fsSL --max-time 30 https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source
      fisher install jorgebucaran/fisher
    end
    fisher update
  " </dev/null \
    || log_warn "fisher plugin sync failed (offline?); re-run bootstrap or 'fisher update' later."
}

ensure_gh_auth() {
  require_command gh "after brew bundle"

  if gh auth token >/dev/null 2>&1; then
    log_success "gh auth check done."
    return
  fi

  if [[ ! -t 0 ]]; then
    log_warn "gh CLI is not authenticated, and bootstrap is not running interactively."
    log_info "Run gh auth login later, then re-run bootstrap.sh."
    return
  fi

  log "Authenticating gh CLI..."
  gh auth login || log_warn "gh auth login did not complete; continuing without it (private fonts and GitHub-hosted tools may be skipped)."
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
# Personal machines only, by the same gate as ssh-keys.sh: the managed SSH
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

  mkdir -p -m 700 "${HOME}/.1password"
  ln -sfn "${target}" "${link}"
  log_success "Linked 1Password's SSH agent socket to ${link}."
}

# Fonts that live in the repo (gitignored, machine-local — currently Berkeley
# Mono, see .gitignore) must be COPIED into ~/Library/Fonts: macOS silently
# refuses to register fonts reached through a symlink, whether the link is the
# directory or the file itself (verified — CoreText resolves the family to
# Helvetica until the real bytes are in place). So this is a copy step, not a
# MANAGED_LINKS entry. Idempotent: only copies files that are missing or stale.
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
# predates the Smulx capability. tmux itself is unaffected — it reads the
# OUTER terminal's terminfo, and kitty/Ghostty both carry Smulx — but every
# program inside tmux resolves TERM=tmux-256color against that stale entry, so
# Neovim degrades undercurl to plain underline (measured: \e[4m against the
# system entry, \e[4:3m + \e[58;2;… against Homebrew ncurses's). Compile the
# modern entry into ~/.terminfo, which ncurses and unibilium both search ahead
# of /usr/share. Fedora's ncurses-base is current, so Linux needs no equivalent.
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

  # Point infocmp at Homebrew ncurses's own terminfo database: without -A it
  # searches ~/.terminfo first, so a stale local entry lacking Smulx would be
  # read back and recompiled over itself.
  if "${infocmp}" -x -A "${ncurses_prefix}/share/terminfo" tmux-256color \
      | "${tic}" -x -o "${HOME}/.terminfo" - 2>/dev/null; then
    log_success "Compiled Homebrew ncurses's tmux-256color terminfo into ~/.terminfo."
  else
    log_warn "Failed to compile tmux-256color terminfo into ~/.terminfo."
  fi
}

setup_git_profile() {
  local local_gitconfig="${SHARED_DIR}/configs/git/local.gitconfig"
  local existing_email
  existing_email="$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git config --file "${local_gitconfig}" user.email 2>/dev/null || true)"

  if [[ -n "${existing_email}" ]]; then
    log_success "Git identity already configured (email: ${existing_email})."
    return
  fi

  if [[ ! -t 0 ]]; then
    log_warn "Git identity needs setup, but bootstrap is not running interactively."
    log_info "Run node shared/lib/git-profile.mjs personal or work later."
    return
  fi

  log "Setting up Git identity..."
  run_node "${SHARED_DIR}/lib/git-profile.mjs"
}

run_update() {
  # Every bootstrap ends with a full upgrade (OS packages, mise tools; see
  # macos/update.sh): bootstrap itself only installs what is missing. Not
  # fatal, so a failed upgrade still leaves a set-up machine.
  log "Running macos/update.sh..."
  "${ROOT_DIR}/macos/update.sh" || log_warn "macos/update.sh failed; re-run it on its own."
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
  # --no-upgrade: a re-run installs what is missing; upgrading is update.sh's job.
  brew bundle --no-upgrade --file "${brewfile_tmp}"

  require_command mise "after brew bundle"

  # gh auth comes BEFORE the fonts sync so a fresh interactive bootstrap gets
  # the licensed fonts in this same run. Both steps degrade gracefully when
  # auth is impossible (non-interactive: ensure_gh_auth warns and returns,
  # fonts.sh then warns and skips — re-run bootstrap after gh auth login).
  log "Checking gh CLI authentication..."
  ensure_gh_auth

  log "Syncing licensed fonts from private repo..."
  "${SHARED_DIR}/lib/fonts.sh"

  # Before linking: ~/.ssh/config is linked only on a personal profile.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  "${SHARED_DIR}/lib/link.sh" macos

  ensure_1password_agent_link

  # After linking: it keys off the ~/.ssh/config link, so personal machines only.
  "${SHARED_DIR}/lib/ssh-keys.sh"

  log "Trusting shared mise config."
  mise -C "${ROOT_DIR}" trust "${SHARED_DIR}/configs/mise/.config/mise/config.toml"

  log "Installing shared runtimes and LSP tooling with mise..."
  # Not fatal: one tool failing to download (or GitHub rate-limiting a run
  # without gh auth) must not skip the local steps after it. Re-run to finish.
  mise -C "${ROOT_DIR}" install --yes \
    || log_warn "mise install did not finish; re-run 'mise install' (after gh auth login if GitHub rate-limited it)."

  log "Configuring Claude Code's statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/claude-statusline.mjs"

  log "Configuring the Antigravity CLI statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/agy-statusline.mjs"

  log "Installing licensed fonts into ~/Library/Fonts..."
  ensure_local_fonts

  log "Ensuring tmux-256color terminfo supports undercurl..."
  ensure_tmux_terminfo

  log "Ensuring fish shell is configured..."
  ensure_fish

  log "Applying macOS defaults..."
  "${MACOS_DIR}/defaults.sh"

  log "Configuring Docker CLI (credentials, plugins)..."
  ensure_docker_config

  log "Ensuring colima runs as a login service..."
  ensure_colima_service

  run_update

  echo
  log_success "initd finished for macOS (profile: $(initd_profile))."
}

# Guarded like linux/bootstrap.sh and linux/setup.sh: sourcing this file to
# reach one helper must not run an entire bootstrap as a side effect.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
