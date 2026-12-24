#!/usr/bin/env bash

# OS-agnostic helpers shared by macos/, linux/, and vm/ bootstrap and update
# scripts. Sourced (needs ROOT_DIR and shared/lib/logging.sh). Keep this file
# free of OS branching and compatible with macOS's /bin/bash 3.2.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing shared/lib/bootstrap.sh}"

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
  local local_gitconfig="${shared_dir}/configs/git/local.gitconfig"
  local existing_email=""
  if [[ -f "${local_gitconfig}" ]]; then
    existing_email="$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      git config --file "${local_gitconfig}" user.email 2>/dev/null || true)"
  fi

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

  log "Configuring Claude Code's statusLine hook for the tmux usage pill..."
  run_node "${shared_dir}/lib/claude-statusline.mjs"

  log "Configuring the Antigravity CLI statusLine hook for the tmux usage pill..."
  run_node "${shared_dir}/lib/agy-statusline.mjs"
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

# Shared convergence + upgrade tail for <platform>/update.sh.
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

  local shared_dir="${SHARED_DIR:-${ROOT_DIR}/shared}"

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    log "Verifying managed symlinks..."
    "${shared_dir}/lib/link.sh" "${platform}"
  fi

  require_command mise "to upgrade mise-managed tools"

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

  log "Pruning .NET runtimes the installed SDKs no longer use..."
  # mise removes an old SDK but not the runtimes, packs and templates it shared
  # the dotnet root with; see shared/lib/dotnet-prune.mjs. Not fatal.
  run_node "${shared_dir}/lib/dotnet-prune.mjs" \
    || log_warn ".NET prune failed; run shared/lib/dotnet-prune.mjs --dry-run to see why."

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    configure_agent_statuslines
    update_fisher_plugins "${platform}/update.sh"
  fi
}
