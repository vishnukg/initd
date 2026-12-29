#!/usr/bin/env bash

# OS-agnostic logging, mise bootstrap runner, and shared bootstrap hook helpers
# sourced by macos/, linux/, and vm/. Keep this file free of OS branching and
# compatible with macOS's /bin/bash 3.2.

ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"

# ── Logging ───────────────────────────────────────────────────────────────────
# Colors via ANSI escapes; honors NO_COLOR (https://no-color.org).
# log_warn/log_error write to stderr so they surface even when stdout is redirected.
INITD_RESET="" INITD_BLUE="" INITD_GREEN="" INITD_YELLOW="" INITD_RED="" INITD_CYAN=""

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  INITD_RESET=$'\033[0m'   INITD_BLUE=$'\033[34m'  INITD_GREEN=$'\033[32m'
  INITD_YELLOW=$'\033[33m' INITD_RED=$'\033[31m'   INITD_CYAN=$'\033[36m'
fi

log()         { printf '%b==>%b %s\n' "${INITD_BLUE}"   "${INITD_RESET}" "$*"; }
log_info()    { printf '%b::%b %s\n'  "${INITD_CYAN}"   "${INITD_RESET}" "$*"; }
log_success() { printf '%bOK %s%b\n'  "${INITD_GREEN}" "$*" "${INITD_RESET}"; }
log_warn()    { printf '%b!!%b %s\n'  "${INITD_YELLOW}" "${INITD_RESET}" "$*" >&2; }
log_error()   { printf '%bERR%b %s\n' "${INITD_RED}"    "${INITD_RESET}" "$*" >&2; }

require_command() {
  local command_name="$1"
  local context="$2"
  command -v "${command_name}" >/dev/null || {
    log_error "${command_name} is required ${context}."
    exit 1
  }
}

# ── Core helpers ──────────────────────────────────────────────────────────────

# mise.run installs to ~/.local/bin; non-fish or SSH shells may omit it.
prepend_local_bin() {
  if [[ -d "${HOME}/.local/bin" && ":${PATH}:" != *":${HOME}/.local/bin:"* ]]; then
    export PATH="${HOME}/.local/bin:${PATH}"
  fi
}

# node comes only from mise, and `mise exec` installs it on demand. Name the
# tool explicitly so a bare `mise exec --` never pulls in unrelated tools.
run_node() {
  mise -C "${ROOT_DIR}" exec node@lts -- node "$@"
}

ensure_user_context() {
  if [[ "${EUID}" == "0" ]]; then
    log_error "Do not run bootstrap with sudo. It manages files and login shell settings for your normal user."
    exit 1
  fi
}

is_interactive() {
  [[ -t 0 ]]
}

# The first release that can parse this repo's mise configs (`skip = true`).
MISE_MIN_VERSION="2026.12.16"

# Only mise.run's build in ~/.local/bin is used: update.sh runs mise's own
# self-update, which a copy from Homebrew or another package manager refuses.
ensure_mise_local() {
  local local_mise="${HOME}/.local/bin/mise" found="" version=""

  if [[ -x "${local_mise}" ]]; then
    version="$("${local_mise}" --version 2>/dev/null | awk 'NR == 1 { print $1 }')" || version=""
    if [[ -n "${version}" ]] && printf '%s\n' "${MISE_MIN_VERSION}" "${version}" | sort -V -C; then
      log_success "mise already installed."
    else
      log "mise ${version:-(unknown version)} is older than ${MISE_MIN_VERSION}, which this config needs; upgrading..."
      "${local_mise}" self-update --yes || install_mise_local
    fi
  else
    found="$(command -v mise)" || found=""
    if [[ -n "${found}" ]]; then
      log "${found} is not the standalone mise, so it may not be able to update itself."
    fi
    install_mise_local
  fi

  # ~/.local/bin can already be on PATH but behind another copy's directory.
  if [[ "$(command -v mise)" != "${local_mise}" ]]; then
    export PATH="${HOME}/.local/bin:${PATH}"
  fi
  found="$(type -aP mise | grep -vxF "${local_mise}" | sort -u | paste -sd ' ' -)" || found=""
  if [[ -n "${found}" ]]; then
    log_warn "Another mise is installed: ${found}. Only ${local_mise} is used; remove the other with its package manager."
  fi
}

install_mise_local() {
  require_command curl "to install mise"
  log "Installing the standalone mise from mise.run into ~/.local/bin..."
  curl -fsSL --max-time 60 https://mise.run | MISE_INSTALL_PATH="${HOME}/.local/bin/mise" sh
  if [[ ! -x "${HOME}/.local/bin/mise" ]]; then
    log_error "mise.run did not install ~/.local/bin/mise."
    exit 1
  fi
}

# ── Shared mise bootstrap & update runner ─────────────────────────────────────

# Link ~/.config/mise before invoking `mise bootstrap` so mise reads miserc.toml
# and config.<env>.toml from this checkout on the very first run.
ensure_mise_config_link() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  local source="${MISE_CONFIG_SOURCE:-${shared_dir}/configs/mise/.config/mise}"
  local target="${HOME}/.config/mise"

  if [[ -L "${target}" && "$(readlink "${target}")" == "${source}" ]]; then
    log_success "mise config already linked (${target})."
  else
    if [[ -e "${target}" || -L "${target}" ]]; then
      local backup="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}/.config/mise"
      mkdir -p "$(dirname "${backup}")"
      log_warn "Backing up unmanaged ${target} -> ${backup}"
      mv "${target}" "${backup}"
    fi
    mkdir -p "$(dirname "${target}")"
    ln -s "${source}" "${target}"
    log_success "Linked ${target} -> ${source}"
  fi

  # Trust the checkout's mise config directory directly (never `--all`, which
  # recursively walks $PWD and trips macOS TCC / trusts unrelated repos under ~;
  # and not "${target}", which mise normalizes from ~/.config/mise to ~).
  mise trust "${source}"
}

has_saved_env() {
  local local_rc="${HOME}/.config/mise/miserc.local.toml"
  [[ -f "${local_rc}" ]] && grep -qE '^[[:space:]]*env[[:space:]]*=' "${local_rc}"
}

# Echoes the env set to pass via `-E`, or empty when the saved env in
# miserc.local.toml should be reused. Platforms that set INITD_DEFAULT_ENV_SET
# have a single env set and never prompt for personal/work.
resolve_env_set() {
  local platform="$1" profile="${2:-}"

  if [[ -z "${profile}" ]]; then
    if has_saved_env; then
      return 0
    fi
    if [[ -n "${INITD_DEFAULT_ENV_SET:-}" ]]; then
      printf '%s\n' "${INITD_DEFAULT_ENV_SET}"
      return 0
    fi
    if ! is_interactive; then
      log_error "No saved mise env set and bootstrap is not interactive."
      log_error "Re-run with: bash bootstrap.sh ${platform} personal   (or: work)"
      return 1
    fi
    printf ':: Machine type [personal/work]: ' >&2
    IFS= read -r profile || profile=""
  fi

  case "${profile}" in
    personal|work) printf '%s-%s\n' "${platform}" "${profile}" ;;
    *)
      log_error "Expected 'personal' or 'work' (no default so a work machine never picks personal)."
      return 1
      ;;
  esac
}

# Callers may define ensure_supported_platform, prepare_platform_env,
# pre_update_platform, and post_update_platform.
run_mise_bootstrap() {
  local platform="$1"
  local profile="${2:-}"

  ensure_user_context
  declare -F ensure_supported_platform >/dev/null && ensure_supported_platform
  declare -F prepare_platform_env >/dev/null && prepare_platform_env
  ensure_mise_local
  ensure_mise_config_link

  local env_set
  env_set="$(resolve_env_set "${platform}" ${profile:+"${profile}"})"

  export INITD_ROOT="${ROOT_DIR}"
  export MISE_DOTFILES_ROOT="${ROOT_DIR}"

  local -a cmd=(mise)
  if [[ -n "${env_set}" ]]; then
    cmd+=(-E "${env_set}")
  fi
  cmd+=(bootstrap --upgrade --force-dotfiles --prune-dotfiles --prompt-vars --yes --raw)
  if [[ -n "${env_set}" ]]; then
    cmd+=(--save-env)
  fi

  log "Running mise bootstrap${env_set:+ (${env_set})}..."
  "${cmd[@]}"

  echo
  log_success "initd finished for ${platform}."
}

run_mise_update() {
  local platform="$1"

  ensure_user_context
  declare -F ensure_supported_platform >/dev/null && ensure_supported_platform
  declare -F prepare_platform_env >/dev/null && prepare_platform_env
  ensure_mise_local
  ensure_mise_config_link

  if ! has_saved_env; then
    log_error "No saved mise env set in ~/.config/mise/miserc.local.toml. Run bootstrap.sh ${platform} first."
    exit 1
  fi

  declare -F pre_update_platform >/dev/null && pre_update_platform

  export INITD_ROOT="${ROOT_DIR}"
  export MISE_DOTFILES_ROOT="${ROOT_DIR}"

  # --upgrade (not --update): upgrades system packages and mise tools without
  # running `git pull --ff-only` on a locally edited initd checkout.
  local -a cmd=(mise bootstrap --self-update --upgrade --force-dotfiles --prune-dotfiles --yes --raw)

  log "Updating ${platform} via mise bootstrap..."
  "${cmd[@]}"

  declare -F post_update_platform >/dev/null && post_update_platform

  log_success "Machine update complete."
}

usage() {
  cat <<EOF
Usage: bootstrap.sh [macos|linux|vm] [personal|work]
       update.sh [macos|linux|vm]

Sets up or updates this machine with mise bootstrap: macos is Apple Silicon,
linux a Fedora desktop, vm a headless Ubuntu box. Detected when not named.

  personal|work   macOS only: the profile to set up or switch to
  -h, --help      show this help
EOF
}

# The one argument parser behind bootstrap.sh and update.sh:
# <platform> [--update] [personal|work | -h|--help].
dispatch_mise_bootstrap_cli() {
  local platform="$1" runner=run_mise_bootstrap
  shift
  if [[ "${1:-}" == --update ]]; then
    runner=run_mise_update
    shift
  fi

  if [[ "$#" -eq 0 ]]; then
    "${runner}" "${platform}"
    return
  fi
  case "$*" in
    -h|--help)
      usage
      return
      ;;
    personal|work)
      if [[ "${runner}" == run_mise_bootstrap && -z "${INITD_DEFAULT_ENV_SET:-}" ]]; then
        run_mise_bootstrap "${platform}" "$1"
        return
      fi
      ;;
  esac
  log_error "Unknown argument: $*"
  usage >&2
  exit 1
}

# ── Shared mise bootstrap hooks ───────────────────────────────────────────────

ensure_gh_auth() {
  local hint="${1:-bootstrap.sh}"
  require_command gh "before authenticating GitHub CLI"

  # Pin github.com explicitly: a work machine signed in to GitHub Enterprise
  # alone would pass a bare `gh auth token`, while mise/fonts/tmux need github.com.
  if gh auth token --hostname github.com >/dev/null 2>&1; then
    log_success "gh auth check done."
    return
  fi

  if ! is_interactive; then
    log_warn "gh CLI is not authenticated, and bootstrap is not running interactively."
    log_info "Run gh auth login --hostname github.com later, then re-run ${hint}."
    return
  fi

  log "Authenticating gh CLI..."
  gh auth login --hostname github.com \
    || log_warn "gh auth login did not complete; continuing without it (private fonts and GitHub-hosted tools may be skipped)."
}

# Syncs licensed fonts from the PRIVATE github.com/vishnukg/fonts repo into
# shared/fonts/ (gitignored). Optional: every failure warns and returns 0 so
# machines without gh auth still bootstrap.
sync_fonts() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  local fonts_dir="${shared_dir}/fonts"
  local fonts_repo="vishnukg/fonts"

  if [[ -d "${fonts_dir}/.git" ]]; then
    log "Updating fonts from private repo (${fonts_repo})..."
    if GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
      -C "${fonts_dir}" pull --ff-only --quiet; then
      log_success "Fonts up to date."
    else
      log_warn "Could not update ${fonts_dir} (offline?) — keeping existing fonts."
    fi
    return 0
  fi

  if [[ -d "${fonts_dir}" ]]; then
    log_warn "${fonts_dir} exists but is not a git clone — skipping sync."
    return 0
  fi

  if ! command -v gh >/dev/null 2>&1 || ! gh auth token --hostname github.com >/dev/null 2>&1; then
    log_warn "gh is not authenticated — skipping private font sync."
    log_info "Run 'gh auth login', then shared/lib/bootstrap.sh fonts to fetch fonts."
    return 0
  fi

  log "Cloning private fonts repo (${fonts_repo})..."
  if GIT_TERMINAL_PROMPT=0 gh repo clone "${fonts_repo}" "${fonts_dir}" -- --quiet; then
    log_success "Fonts cloned into ${fonts_dir}."
  else
    log_warn "Could not clone ${fonts_repo} — continuing without licensed fonts."
  fi
}

# Writes the PUBLIC halves of the 1Password SSH keys named by the managed SSH
# config ("exe.dev" -> id_ed25519_exe.pub, "GitHub" -> id_ed25519_github.pub).
# Acts only when ~/.ssh/config is the managed link (personal desktop machines).
sync_ssh_keys() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  [[ "$(readlink "${HOME}/.ssh/config" 2>/dev/null || true)" == "${shared_dir}/configs/ssh/.ssh/config" ]] || return 0

  chmod 700 "${HOME}/.ssh"

  local agent="${HOME}/.1password/agent.sock"
  local listing
  listing="$(SSH_AUTH_SOCK="${agent}" ssh-add -L 2>/dev/null || true)"

  local entry item pub legacy key
  for entry in "exe.dev:id_ed25519_exe.pub:id_ed25519_exe" "GitHub:id_ed25519_github.pub:id_ed25519"; do
    IFS=: read -r item pub legacy <<< "${entry}"
    pub="${HOME}/.ssh/${pub}"
    key="$(awk -v item="${item}" 'tolower($3) == tolower(item) { print; exit }' <<< "${listing}")"

    if [[ -n "${key}" ]]; then
      # 0600 although public: avoids "UNPROTECTED" warnings when agent is locked.
      printf "%s\n" "${key}" > "${pub}"
      chmod 600 "${pub}"
      log_success "${item} public key written from 1Password (${pub})."
    elif [[ -f "${pub}" ]]; then
      log_warn "1Password's SSH agent is not serving '${item}'; keeping ${pub}. Unlock 1Password before using it."
    else
      log_warn "No ${item} key: 1Password's SSH agent is not serving '${item}'."
      log_info "  1Password > Settings > Developer > Use the SSH agent, with the '${item}' SSH Key"
      log_info "  item in the Private vault (docs/remote-dev-box.md), then re-run shared/lib/bootstrap.sh ssh-keys."
    fi

    if [[ -f "${HOME}/.ssh/${legacy}" ]]; then
      log_warn "An old on-disk ${item} key is still at ~/.ssh/${legacy}. Remove it from"
      log_warn "  the account it is registered with, then delete the file."
    fi
  done
}

configure_agent_statuslines() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  log "Configuring Claude Code and Antigravity CLI statusLine hooks..."
  run_node "${shared_dir}/lib/agent-statuslines.mjs"
}

run_dotnet_prune() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  log "Pruning .NET runtimes the installed SDKs no longer use..."
  # mise removes an old SDK but not the runtimes, packs and templates it shared
  # the dotnet root with; see shared/lib/dotnet-prune.mjs. Not fatal.
  run_node "${shared_dir}/lib/dotnet-prune.mjs" \
    || log_warn ".NET prune failed; run shared/lib/dotnet-prune.mjs --dry-run to see why."
}

sync_fisher_plugins() {
  # stdin is /dev/null because fisher reads plugin names from any non-tty stdin
  # and waits for EOF: a piped or scripted bootstrap would hang here forever.
  log "Syncing fisher plugins..."
  fish -c "
    if not functions -q fisher
      curl -fsSL --max-time 30 https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source
      fisher install jorgebucaran/fisher
    else
      fisher update
    end
  " </dev/null \
    || log_warn "fisher plugin sync failed (offline?); re-run bootstrap or 'fisher update' later."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  prepend_local_bin
  case "${1:-}" in
    gh-auth) ensure_gh_auth ;;
    fonts) sync_fonts ;;
    ssh-keys) sync_ssh_keys ;;
    agent-statuslines) configure_agent_statuslines ;;
    dotnet-prune) run_dotnet_prune ;;
    fisher)
      if ! command -v fish >/dev/null 2>&1; then
        log_warn "fish not found; skipping fisher plugin sync."
      else
        sync_fisher_plugins
      fi
      ;;
    *)
      printf 'Usage: %s <gh-auth|fonts|ssh-keys|agent-statuslines|dotnet-prune|fisher>\n' "${0##*/}" >&2
      exit 1
      ;;
  esac
fi
