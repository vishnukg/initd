#!/usr/bin/env bash

# OS-agnostic logging, profile, bootstrap, and update helpers shared by macos/,
# linux/, and vm/. Sourced (honors ROOT_DIR if already set). Keep this file
# free of OS branching and compatible with macOS's /bin/bash 3.2.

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

# ── Machine profile & summary ─────────────────────────────────────────────────
# Must match PERSONAL_EMAIL in shared/lib/git-profile.mjs.
INITD_PERSONAL_EMAIL="vishnukg@gmail.com"

# The email git-profile.mjs wrote into local.gitconfig, or nothing.
# Guard on file existence so a fresh CLT-less Mac never invokes /usr/bin/git
# before ensure_xcode_clt runs. Global/system git config are ignored: git
# parses them even with --file, and an unreadable ~/.gitconfig would otherwise
# read as "no email".
initd_email() {
  local file="${SHARED_DIR:-${ROOT_DIR}/shared}/configs/git/local.gitconfig"
  [[ -f "${file}" ]] || return 0
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git config --file "${file}" user.email 2>/dev/null || true
}

# personal | work | unset
initd_profile() {
  local email
  email="$(initd_email)"
  if [[ -z "${email}" ]]; then
    echo unset
  elif [[ "${email}" == "${INITD_PERSONAL_EMAIL}" ]]; then
    echo personal
  else
    echo work
  fi
}

# "macOS 27.2 (arm64)", "Fedora Linux 44 (Workstation Edition) (x86_64)", ...
initd_os() {
  local name
  if [[ "$(uname -s)" == Darwin ]]; then
    name="macOS $(sw_vers -productVersion 2>/dev/null || echo unknown)"
  else
    # shellcheck disable=SC1091
    name="$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-${NAME:-Linux}}")" || name="Linux"
  fi
  echo "${name} ($(uname -m))"
}

log_bootstrap_summary() {
  local profile email
  profile="$(initd_profile)"
  email="$(initd_email)"
  log "initd ${1} bootstrap"
  log_info "OS:       $(initd_os)"
  case "${profile}" in
    unset) log_info "Profile:  not set yet (bootstrap asks for personal or work)" ;;
    *)     log_info "Profile:  ${profile} (${email})" ;;
  esac
  # shared/configs/git/gitconfig includes local.gitconfig by this literal path,
  # so a clone elsewhere links fine but git then refuses to commit.
  if [[ "${ROOT_DIR}" != "${HOME}/.config/initd" ]]; then
    log_warn "initd is at ${ROOT_DIR}, not ~/.config/initd: git will not find local.gitconfig (no email, so no commits)."
  fi
}

# ── Shared bootstrap / update helpers ─────────────────────────────────────────

# mise.run installs to ~/.local/bin; non-fish or SSH shells may omit it.
prepend_local_bin() {
  if [[ -d "${HOME}/.local/bin" && ":${PATH}:" != *":${HOME}/.local/bin:"* ]]; then
    export PATH="${HOME}/.local/bin:${PATH}"
  fi
}

# node comes only from mise, and `mise exec` installs it on demand for the steps
# that run before `mise install`. Name the tool: once ~/.config/mise is linked,
# a bare `mise exec --` installs every missing tool in the global config first,
# so the first node step would silently become the whole toolchain install.
run_node() {
  mise -C "${ROOT_DIR}" exec node@lts -- node "$@"
}

ensure_user_context() {
  if [[ "${EUID}" == "0" ]]; then
    log_error "Do not run bootstrap with sudo. It manages files and login shell settings for your normal user."
    exit 1
  fi
}

read_package_list() {
  local file="$1" pkg
  [[ -f "${file}" ]] || { log_error "Missing ${file}"; exit 1; }
  while IFS= read -r pkg; do
    pkg="${pkg%%#*}"
    pkg="${pkg//[[:space:]]/}"
    [[ -z "${pkg}" ]] && continue
    printf '%s\n' "${pkg}"
  done < "${file}"
}

ensure_mise_local() {
  prepend_local_bin
  if command -v mise >/dev/null 2>&1; then
    log_success "mise already installed."
    return
  fi

  require_command curl "to install mise"
  log "Installing mise from mise.run..."
  curl -fsSL --max-time 60 https://mise.run | sh
  prepend_local_bin
  require_command mise "after mise.run install"
}

is_interactive() {
  [[ -t 0 ]]
}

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

setup_git_profile() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  local existing_email
  existing_email="$(initd_email)"

  if [[ -n "${existing_email}" ]]; then
    log_success "Git identity already configured (email: ${existing_email})."
    return
  fi

  if ! is_interactive; then
    log_warn "Git identity needs setup, but bootstrap is not running interactively."
    log_info "Run node shared/lib/git-profile.mjs personal or work later."
    return
  fi

  log "Setting up Git identity..."
  run_node "${shared_dir}/lib/git-profile.mjs"
}

# Syncs licensed fonts from the PRIVATE github.com/vishnukg/fonts repo into
# shared/fonts/ (gitignored). Optional: every failure warns and returns 0 so
# machines without gh auth still bootstrap. Run BEFORE link_managed_configs.
sync_fonts() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  local fonts_dir="${shared_dir}/fonts"
  local fonts_repo="vishnukg/fonts"

  if [[ -d "${fonts_dir}/.git" ]]; then
    log "Updating fonts from private repo (${fonts_repo})..."
    # Credentials straight from gh: link.mjs swaps ~/.gitconfig for the tracked
    # one, and this repo is private.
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

  # link.mjs creates ~/.ssh with 0755; tighten even before 1Password is unlocked.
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

link_managed_configs() {
  local platform="$1"
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"
  run_node "${shared_dir}/lib/link.mjs" "${platform}"
}

ensure_mise_tools() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  log "Trusting shared mise config."
  mise -C "${ROOT_DIR}" trust "${shared_dir}/configs/mise/.config/mise/config.toml"

  log "Installing shared runtimes and LSP tooling with mise..."
  # Not fatal: one tool failing to download (or GitHub rate-limiting a run
  # without gh auth) must not skip the local steps after it. Re-run to finish.
  mise -C "${ROOT_DIR}" install --yes \
    || log_warn "mise install did not finish; re-run 'mise install' (after gh auth login if GitHub rate-limited it)."
}

configure_agent_statuslines() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  log "Configuring Claude Code and Antigravity CLI statusLine hooks..."
  run_node "${shared_dir}/lib/agent-statuslines.mjs"
}

ensure_fish_in_shells() {
  local fish_path="$1"

  if ! grep -qxF "${fish_path}" /etc/shells; then
    log "Adding ${fish_path} to /etc/shells."
    printf '%s\n' "${fish_path}" | sudo tee -a /etc/shells >/dev/null \
      || { log_error "Failed to add fish to /etc/shells — check sudo access."; exit 1; }
  else
    log_success "fish already in /etc/shells."
  fi
}

sync_fisher_plugins() {
  # stdin is /dev/null because fisher reads plugin names from any non-tty stdin
  # and waits for EOF: a piped or scripted bootstrap would hang here forever.
  # On a fresh machine, `fisher install jorgebucaran/fisher` installs everything
  # listed in fish_plugins in one pass; otherwise update existing plugins.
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

# Caller supplies get_login_shell <user> and set_login_shell <user> <shell>.
ensure_fish_shell() {
  local context="$1"
  require_command fish "${context}"

  local fish_path account_name login_shell
  fish_path="$(command -v fish)"
  account_name="${USER:-$(id -un)}"

  ensure_fish_in_shells "${fish_path}"

  login_shell="$(get_login_shell "${account_name}")"
  if [[ "${login_shell}" != "${fish_path}" ]]; then
    log "Setting fish as default shell for ${account_name}."
    set_login_shell "${account_name}" "${fish_path}"
  else
    log_success "fish is already the default shell."
  fi

  sync_fisher_plugins
}

update_fisher_plugins() {
  local caller="${1:-update.sh}"

  if command -v fish >/dev/null 2>&1 && fish -c "type -q fisher" 2>/dev/null; then
    log "Updating fish plugins..."
    # fisher reads plugin names from a non-tty stdin; /dev/null keeps it from
    # waiting. Not fatal: a failed plugin fetch must not skip later steps.
    fish -c "fisher update" </dev/null \
      || log_warn "fisher update failed; re-run ${caller} or 'fisher update' later."
  fi
}

run_dotnet_prune() {
  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  log "Pruning .NET runtimes the installed SDKs no longer use..."
  # mise removes an old SDK but not the runtimes, packs and templates it shared
  # the dotnet root with; see shared/lib/dotnet-prune.mjs. Not fatal.
  run_node "${shared_dir}/lib/dotnet-prune.mjs" \
    || log_warn ".NET prune failed; run shared/lib/dotnet-prune.mjs --dry-run to see why."
}

# Shared convergence + upgrade tail for each platform's update_platform().
# Usage: update_shared_tools <platform> [--self-update] [--from-bootstrap]
#   --self-update     run `mise self-update --yes` (non-fatal; for mise.run installs)
#   --from-bootstrap  skip steps bootstrap just ran (links, mise install, hooks, fisher)
update_shared_tools() {
  local platform="$1"
  shift
  local self_update=0 from_bootstrap=0
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --self-update) self_update=1 ;;
      --from-bootstrap) from_bootstrap=1 ;;
      *) log_error "update_shared_tools: unknown option: $1"; return 1 ;;
    esac
    shift
  done

  require_command mise "to upgrade mise-managed tools"

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    log "Verifying managed symlinks..."
    link_managed_configs "${platform}"
  fi

  if [[ "${self_update}" -eq 1 ]]; then
    log "Updating mise..."
    mise -C "${ROOT_DIR}" self-update --yes \
      || log_warn "mise self-update failed; continuing with installed version."
  fi

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    ensure_mise_tools
  fi

  log "Upgrading mise-managed tools..."
  mise -C "${ROOT_DIR}" upgrade --yes

  run_dotnet_prune

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    configure_agent_statuslines
    update_fisher_plugins "update.sh"
  fi
}

# Every bootstrap ends with a full upgrade (OS packages, mise tools):
# bootstrap itself only installs what is missing. Not fatal, so a failed
# upgrade still leaves a set-up machine. A separate process, not a function or
# subshell: bash ignores set -e in anything before `||`, so update_platform
# would run past a failed upgrade and still report success.
run_update() {
  local platform="$1"
  log "Running platform updates..."
  "${ROOT_DIR}/${platform}/bootstrap.sh" --update --from-bootstrap \
    || log_warn "Platform update failed; re-run update.sh ${platform} on its own."
}

# Shared CLI entry point for <platform>/bootstrap.sh (bootstrap and --update).
dispatch_bootstrap_cli() {
  case "${1:-}" in
    "")
      main
      ;;
    -h|--help)
      usage
      ;;
    --update)
      shift
      if [[ "$#" -eq 0 ]]; then
        update_platform 0
      elif [[ "$#" -eq 1 && "$1" == --from-bootstrap ]]; then
        update_platform 1
      elif [[ "$#" -eq 1 && ( "$1" == -h || "$1" == --help ) ]]; then
        usage
      else
        log_error "Unknown argument: $1"
        usage >&2
        exit 1
      fi
      ;;
    *)
      log_error "Unknown argument: $1"
      usage >&2
      exit 1
      ;;
  esac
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
