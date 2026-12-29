#!/usr/bin/env bash
set -euo pipefail

# Thin macOS bootstrap & updater wrapper around `mise bootstrap`.
# All shared mise runner logic lives in shared/lib/bootstrap.sh; declarative
# config lives in shared/configs/mise/.config/mise/config.macos*.toml; bespoke
# macOS hooks live in macos/hooks.sh.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# Brings in shared/lib/bootstrap.sh and prepare_platform_env.
# shellcheck disable=SC1091
source "${ROOT_DIR}/macos/hooks.sh"

ensure_supported_platform() {
  if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    log_error "macOS bootstrap requires Apple Silicon in a native arm64 shell (Homebrew prefix /opt/homebrew)."
    exit 1
  fi
}

post_update_platform() {
  log "Checking for Homebrew formulae outside the mise config..."
  mise bootstrap packages prune --dry-run || true
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_mise_bootstrap_cli macos "$@"
fi
