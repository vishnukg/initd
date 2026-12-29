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
INITD_PERSONAL_EMAIL="vishnukg@gmail.com"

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

ensure_mise_local() {
  prepend_local_bin
  if command -v mise >/dev/null 2>&1; then
    # Existing machines may have an older mise that predates `mise bootstrap`
    # subcommands (files, services, packages prune). Upgrade in place first.
    if mise bootstrap files --help >/dev/null 2>&1 \
        && mise bootstrap services --help >/dev/null 2>&1 \
        && mise bootstrap packages prune --help >/dev/null 2>&1; then
      log_success "mise already installed."
      return
    fi
    log "Upgrading older mise to a release with full mise bootstrap support..."
    if mise_can_self_update && mise self-update --yes; then
      log_success "mise upgraded."
      return
    fi
  fi

  require_command curl "to install mise"
  log "Installing mise from mise.run..."
  curl -fsSL --max-time 60 https://mise.run | sh
  prepend_local_bin
  require_command mise "after mise.run install"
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

  mise trust --all "${target}"
}

has_saved_env() {
  local local_rc="${HOME}/.config/mise/miserc.local.toml"
  [[ -f "${local_rc}" ]] && grep -qE '^[[:space:]]*env[[:space:]]*=' "${local_rc}"
}

# Read a legacy in-repo shared/configs/git/local.gitconfig without invoking git
# when the file is absent (avoids triggering Xcode CLT prompts on fresh Macs).
legacy_git_email() {
  local file="${SHARED_DIR:-${ROOT_DIR}/shared}/configs/git/local.gitconfig"
  [[ -f "${file}" ]] || return 0
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git config --file "${file}" user.email 2>/dev/null || true
}

# One-time migration for machines that predate mise bootstrap: detect personal
# vs work from shared/configs/git/local.gitconfig, preserve any work email in
# mise vars, and remove the stale in-repo file so it cannot shadow
# ~/.config/git/local.gitconfig when switching profiles later.
migrate_legacy_git_profile() {
  local legacy_file="${SHARED_DIR:-${ROOT_DIR}/shared}/configs/git/local.gitconfig"
  [[ -f "${legacy_file}" ]] || return 1

  local email
  email="$(legacy_git_email)"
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

# Echoes the env set to pass via `-E` (<platform>-personal or <platform>-work),
# or empty when the saved env in miserc.local.toml should be reused.
resolve_env_set() {
  local platform="$1"
  local requested="${2:-}"
  local migrated=""
  # Always drain any legacy in-repo local.gitconfig so a stale personal email
  # can never leak into a work machine via shared/configs/git/gitconfig's include.
  migrated="$(migrate_legacy_git_profile || true)"

  case "${requested}" in
    personal) printf '%s-personal\n' "${platform}"; return 0 ;;
    work)     printf '%s-work\n' "${platform}"; return 0 ;;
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
    printf '%s-%s\n' "${platform}" "${migrated}"
    return 0
  fi

  if ! is_interactive; then
    log_error "No saved mise env set and bootstrap is not interactive."
    log_info "Re-run with: bash bootstrap.sh ${platform} personal   (or: work)"
    return 1
  fi

  local answer=""
  printf ':: Machine type [personal/work]: ' >&2
  IFS= read -r answer || answer=""
  case "${answer}" in
    personal) printf '%s-personal\n' "${platform}" ;;
    work)     printf '%s-work\n' "${platform}" ;;
    *)
      log_error "Expected 'personal' or 'work' (no default so a work machine never picks personal)."
      return 1
      ;;
  esac
}

# Homebrew-installed mise (/opt/homebrew/bin/mise) disables `mise self-update`;
# skip --self-update there so updates don't abort before upgrading packages/tools.
mise_can_self_update() {
  local mise_bin
  mise_bin="$(command -v mise 2>/dev/null || true)"
  [[ -n "${mise_bin}" && "${mise_bin}" != /opt/homebrew/* ]]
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
  env_set="$(resolve_env_set "${platform}" "${profile}")"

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

  local -a cmd=(mise bootstrap)
  if mise_can_self_update; then
    cmd+=(--self-update)
  fi
  # --upgrade (not --update): upgrades system packages and mise tools without
  # running `git pull --ff-only` on a locally edited initd checkout.
  cmd+=(--upgrade --force-dotfiles --prune-dotfiles --yes --raw)

  log "Updating ${platform} via mise bootstrap..."
  "${cmd[@]}"

  declare -F post_update_platform >/dev/null && post_update_platform

  log_success "Machine update complete."
}

dispatch_mise_bootstrap_cli() {
  local platform="$1"
  shift
  case "${1:-}" in
    -h|--help)
      usage
      ;;
    --update)
      shift
      if [[ "$#" -eq 0 ]]; then
        run_mise_update "${platform}"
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
      run_mise_bootstrap "${platform}" "${1:-}"
      ;;
    *)
      log_error "Unknown argument: $1"
      usage >&2
      exit 1
      ;;
  esac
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
