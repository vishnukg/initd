#!/usr/bin/env bash
set -euo pipefail

# Thin macOS bootstrap & updater wrapper around `mise bootstrap`.
# Installs mise via mise.run if missing, links ~/.config/mise to this repo's
# mise config dir, resolves the machine profile (macos-personal / macos-work),
# and hands the entire machine setup/upgrade off to mise.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED_DIR="${ROOT_DIR}/shared"
MISE_CONFIG_SOURCE="${SHARED_DIR}/configs/mise/.config/mise"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

usage() {
  cat <<EOF
Usage: ${0##*/} [personal|work]
       ${0##*/} --update

Bootstrap or update macOS (Apple Silicon) via mise bootstrap.

Options:
  personal    Bootstrap or switch this Mac to the macos-personal env set.
  work        Bootstrap or switch this Mac to the macos-work env set.
  --update    Update packages, mise tools, dotfiles, and hooks.
  -h, --help  Show this help.
EOF
}

ensure_supported_platform() {
  if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    log_error "macOS bootstrap requires Apple Silicon in a native arm64 shell (Homebrew at /opt/homebrew)."
    exit 1
  fi
}

prepend_macos_paths() {
  prepend_local_bin
  # Add /opt/homebrew/bin unconditionally: on a brand-new Mac it doesn't exist
  # until `mise bootstrap` creates it in the packages step, and downstream hooks
  # (gh-auth, fonts, fisher, docker-config) inherit PATH from here.
  if [[ ":${PATH}:" != *":/opt/homebrew/bin:"* ]]; then
    export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:${PATH}"
  fi
}

ensure_mise() {
  prepend_macos_paths
  ensure_mise_local
}

# Link ~/.config/mise before invoking `mise bootstrap` so mise reads miserc.toml
# and config.<env>.toml from this checkout on the very first run.
ensure_mise_config_link() {
  local target="${HOME}/.config/mise"
  local source="${MISE_CONFIG_SOURCE}"

  if [[ -L "${target}" && "$(readlink "${target}")" == "${source}" ]]; then
    log_success "mise config already linked (${target})."
  else
    if [[ -e "${target}" || -L "${target}" ]]; then
      local backup="${BACKUP_ROOT}/.config/mise"
      mkdir -p "$(dirname "${backup}")"
      log_warn "Backing up unmanaged ${target} -> ${backup}"
      mv "${target}" "${backup}"
    fi
    mkdir -p "$(dirname "${target}")"
    ln -s "${source}" "${target}"
    log_success "Linked ${target} -> ${source}"
  fi

  mise trust --all "${target}"
}

has_saved_env() {
  local local_rc="${HOME}/.config/mise/miserc.local.toml"
  [[ -f "${local_rc}" ]] && grep -qE '^[[:space:]]*env[[:space:]]*=' "${local_rc}"
}

# One-time migration for existing Macs that predate mise bootstrap: detect
# personal vs work from the old shared/configs/git/local.gitconfig, preserve any
# work email in mise vars, and remove the stale in-repo file so it cannot shadow
# ~/.config/git/local.gitconfig when switching profiles later.
migrate_legacy_git_profile() {
  local legacy_file="${SHARED_DIR}/configs/git/local.gitconfig"
  [[ -f "${legacy_file}" ]] || return 1

  local email
  email="$(initd_email)"
  [[ -n "${email}" ]] || return 1

  if [[ "${email}" == "${INITD_PERSONAL_EMAIL}" ]]; then
    rm -f "${legacy_file}"
    log_info "Migrated legacy personal Git profile from ${legacy_file}." >&2
    printf 'personal\n'
    return 0
  fi

  mise vars "git_email=${email}" >/dev/null
  rm -f "${legacy_file}"
  log_info "Migrated legacy work Git email (${email}) into mise vars." >&2
  printf 'work\n'
  return 0
}

# Echoes the env set to pass via `-E` (macos-personal or macos-work), or empty
# when the saved env in miserc.local.toml should be reused.
resolve_env_set() {
  local requested="${1:-}"
  local migrated=""
  # Always drain any legacy in-repo local.gitconfig so a stale personal email
  # can never leak into a work machine via shared/configs/git/gitconfig's include.
  migrated="$(migrate_legacy_git_profile || true)"

  case "${requested}" in
    personal) printf 'macos-personal\n'; return 0 ;;
    work)     printf 'macos-work\n'; return 0 ;;
    "") ;;
    *)
      log_error "Unknown profile: ${requested} (expected personal or work)."
      return 1
      ;;
  esac

  if has_saved_env; then
    return 0
  fi

  if [[ -n "${migrated}" ]]; then
    printf 'macos-%s\n' "${migrated}"
    return 0
  fi

  if ! is_interactive; then
    log_error "No saved mise env set and bootstrap is not interactive."
    log_info "Re-run with: bash bootstrap.sh macos personal   (or: work)"
    return 1
  fi

  local answer=""
  printf ':: Machine type [personal/work]: ' >&2
  IFS= read -r answer || answer=""
  case "${answer}" in
    personal) printf 'macos-personal\n' ;;
    work)     printf 'macos-work\n' ;;
    *)
      log_error "Expected 'personal' or 'work' (no default so a work machine never picks personal)."
      return 1
      ;;
  esac
}

# Existing Macs may still have Homebrew-installed mise (/opt/homebrew/bin/mise),
# whose build disables `mise self-update`; skip --self-update there so updates
# don't abort before upgrading packages and tools.
mise_can_self_update() {
  local mise_bin
  mise_bin="$(command -v mise 2>/dev/null || true)"
  [[ -n "${mise_bin}" && "${mise_bin}" != /opt/homebrew/* ]]
}

bootstrap_macos() {
  local profile="${1:-}"
  ensure_user_context
  ensure_supported_platform
  ensure_mise
  ensure_mise_config_link

  local env_set
  env_set="$(resolve_env_set "${profile}")"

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
  log_success "initd finished for macOS."
}

update_platform() {
  ensure_user_context
  ensure_supported_platform
  ensure_mise
  ensure_mise_config_link

  if ! has_saved_env; then
    log_error "No saved mise env set in ~/.config/mise/miserc.local.toml. Run bootstrap.sh macos first."
    exit 1
  fi

  export INITD_ROOT="${ROOT_DIR}"
  export MISE_DOTFILES_ROOT="${ROOT_DIR}"

  local -a cmd=(mise bootstrap)
  if mise_can_self_update; then
    cmd+=(--self-update)
  fi
  # --upgrade (not --update): upgrades brew formulae/casks and mise tools
  # without running `git pull --ff-only` on a locally edited initd checkout.
  cmd+=(--upgrade --force-dotfiles --prune-dotfiles --yes --raw)

  log "Updating macOS via mise bootstrap..."
  "${cmd[@]}"

  log "Checking for Homebrew formulae outside the mise config..."
  mise bootstrap packages prune --dry-run || true

  log_success "Machine update complete."
}

main() {
  case "${1:-}" in
    -h|--help)
      usage
      ;;
    --update)
      shift
      if [[ "$#" -eq 0 ]]; then
        update_platform
      elif [[ "$#" -eq 1 && ( "$1" == -h || "$1" == --help ) ]]; then
        usage
      else
        log_error "Unknown argument: $1"
        usage >&2
        exit 1
      fi
      ;;
    ""|personal|work)
      if [[ "$#" -gt 1 ]]; then
        log_error "Unknown argument: $2"
        usage >&2
        exit 1
      fi
      bootstrap_macos "${1:-}"
      ;;
    *)
      log_error "Unknown argument: $1"
      usage >&2
      exit 1
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
