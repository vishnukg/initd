#!/usr/bin/env bash
set -euo pipefail

# Thin macOS bootstrap & updater wrapper around `mise bootstrap`.
# All shared mise runner logic lives in shared/lib/bootstrap.sh; declarative
# config lives in shared/configs/mise/.config/mise/config.macos*.toml; bespoke
# macOS hooks live in macos/hooks.sh.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED_DIR="${ROOT_DIR}/shared"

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
    log_error "macOS bootstrap requires Apple Silicon in a native arm64 shell (Homebrew prefix /opt/homebrew)."
    exit 1
  fi
}

prepare_platform_env() {
  # Add /opt/homebrew/bin unconditionally: on a brand-new Mac it doesn't exist
  # until `mise bootstrap` creates it in the packages step, and downstream hooks
  # (gh-auth, fonts, fisher, docker-config) inherit PATH from here.
  if [[ ":${PATH}:" != *":/opt/homebrew/bin:"* ]]; then
    export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:${PATH}"
  fi
  # Prepend ~/.local/bin after /opt/homebrew/bin so mise.run's binary always
  # takes precedence over any legacy Homebrew-installed mise.
  prepend_local_bin
}

post_update_platform() {
  log "Checking for Homebrew formulae outside the mise config..."
  mise bootstrap packages prune --dry-run || true
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_mise_bootstrap_cli macos "$@"
fi
