#!/usr/bin/env bash
set -euo pipefail

# macOS-specific hooks invoked by mise bootstrap ([bootstrap.hooks] in
# shared/configs/mise/.config/mise/config.macos.toml). Everything declarative
# (Xcode CLT, Homebrew packages/casks, dotfiles, defaults, Colima LaunchAgent,
# fish login shell, mise tools) lives in the mise config files.
# Bash 3.2 safe and sourceable for tests.

ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
MACOS_DIR="${MACOS_DIR:-${ROOT_DIR}/macos}"
SHARED_DIR="${SHARED_DIR:-${ROOT_DIR}/shared}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

# Also run by macos/bootstrap.sh, before anything is installed.
prepare_platform_env() {
  # Add /opt/homebrew/bin unconditionally: on a brand-new Mac it doesn't exist
  # until `mise bootstrap` creates it in the packages step, and downstream hooks
  # (gh-auth, fonts, fisher, docker-config) inherit PATH from here.
  if [[ ":${PATH}:" != *":/opt/homebrew/bin:"* ]]; then
    export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:${PATH}"
  fi
  # Keep ~/.local/bin ahead of /opt/homebrew/bin so mise.run's binary stays first.
  prepend_local_bin
}

# The shared SSH config names 1Password's agent as ~/.1password/agent.sock,
# where the Linux app puts it. The macOS app keeps it inside its sandboxed
# Group Container (a path with a space in it), so link it to the Linux one.
# Dangles harmlessly until Settings > Developer > Use the SSH agent is on,
# which is why this stays a hook (mise [dotfiles] rejects missing sources).
# Personal machines only, keyed off the managed ~/.ssh/config symlink.
ensure_1password_agent_link() {
  local target="${HOME}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  local link="${HOME}/.1password/agent.sock"

  if [[ "$(readlink "${HOME}/.ssh/config" 2>/dev/null || true)" != "${SHARED_DIR}/configs/ssh/.ssh/config" ]]; then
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

# videv.app opens the dev box in kitty, from Spotlight or the Dock. `open -n`
# starts a separate kitty, so cmd+tab moves between local and dev box windows.
# Personal machines only, like the 1Password link above.
ensure_videv_app() {
  local app="${HOME}/Applications/videv.app"
  # shellcheck disable=SC2016  # $HOME is for the app to expand
  local script='do shell script "open -na kitty --args -o \"shell=/bin/sh $HOME/.config/kitty/dev-box.sh\""'
  local current=""
  [[ -e "${app}" ]] && current="$(osadecompile "${app}" 2>/dev/null || true)"

  if [[ -e "${app}" && "${current}" != *kitty/dev-box.sh* ]]; then
    log_warn "Leaving existing ${app} untouched (initd did not make it)."
    return
  fi

  if [[ "$(readlink "${HOME}/.ssh/config" 2>/dev/null || true)" != "${SHARED_DIR}/configs/ssh/.ssh/config" ]]; then
    if [[ -e "${app}" ]]; then
      rm -rf "${app}"
      log "Removed the personal dev box app (${app})."
    fi
    return 0
  fi

  # macOS keeps a custom icon in a file named "Icon" plus a carriage return.
  if [[ "${current}" == "${script}" && -e "${app}/Icon"$'\r' ]]; then
    log_success "Dev box app already installed."
    return
  fi

  mkdir -p "${HOME}/Applications"
  if ! osacompile -o "${app}" -e "${script}"; then
    log_warn "Could not create ${app}; use \`kitty ssh dev\` for the dev box."
    return
  fi
  # The same call as pasting an icon in Finder's Get Info. Replacing the app's own
  # applet.icns does nothing on macOS 26, which reads the icon from Assets.car.
  osascript -l JavaScript -e '
    ObjC.import("AppKit");
    function run(argv) {
      const image = $.NSImage.alloc.initWithContentsOfFile(argv[0]);
      if (!$.NSWorkspace.sharedWorkspace.setIconForFileOptions(image, argv[1], 0)) throw new Error("icon not set");
    }' "${MACOS_DIR}/configs/videv/icon.png" "${app}" >/dev/null ||
    log_warn "Could not set the icon of ${app}; it works without one."
  log_success "Installed the dev box app: open videv from Spotlight."
}

# Fonts that live in the repo (gitignored, optional private vishnukg/fonts —
# currently Berkeley Mono) must be COPIED into ~/Library/Fonts: macOS CoreText
# silently refuses to register fonts reached through a symlink. Kept as a hook
# because shared/fonts/ is absent on unauthenticated machines. Idempotent.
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

# Two settings the docker formula needs that Docker Desktop used to provide:
# credsStore=osxkeychain and cliPluginsExtraDirs for brew-installed plugins.
ensure_docker_config() {
  require_command docker-credential-osxkeychain "after mise bootstrap packages"

  run_node "${MACOS_DIR}/docker-config.mjs" \
    || { log_error "Failed to update ${HOME}/.docker/config.json"; exit 1; }
}

# macOS ships a 2009-era tmux-256color terminfo in /usr/share/terminfo that
# predates Smulx (undercurl). Compile Homebrew ncurses's entry into ~/.terminfo.
ensure_tmux_terminfo() {
  local ncurses_prefix="" infocmp tic
  ncurses_prefix="$(mise -C "${ROOT_DIR}" bootstrap packages where brew:ncurses 2>/dev/null)" || ncurses_prefix=""
  infocmp="${ncurses_prefix}/bin/infocmp"
  tic="${ncurses_prefix}/bin/tic"

  if [[ ! -x "${infocmp}" || ! -x "${tic}" ]]; then
    log_warn "Homebrew ncurses not found; tmux-256color terminfo not updated (Neovim undercurl inside tmux will render as underline)."
    return
  fi

  if grep -q 'Smulx=' <<<"$("${infocmp}" -x -A "${HOME}/.terminfo" tmux-256color 2>/dev/null)"; then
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
# Running it here moves that wait into bootstrap/update. `mise which`, not
# `mise exec claude-code@latest`: exec can resolve a different version.
prescan_claude() {
  local claude_bin
  log "Running Claude Code once so macOS scans it now..."
  if ! claude_bin="$(mise -C "${ROOT_DIR}" which claude)" || ! "${claude_bin}" --version; then
    log_warn "Could not run Claude Code; its next launch may be slow while macOS scans it."
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  prepare_platform_env
  case "${1:-}" in
    1password-agent) ensure_1password_agent_link ;;
    videv-app) ensure_videv_app ;;
    local-fonts) ensure_local_fonts ;;
    docker-config) ensure_docker_config ;;
    tmux-terminfo) ensure_tmux_terminfo ;;
    prescan-claude) prescan_claude ;;
    *)
      printf 'Usage: %s <1password-agent|videv-app|local-fonts|docker-config|tmux-terminfo|prescan-claude>\n' "${0##*/}" >&2
      exit 1
      ;;
  esac
fi
