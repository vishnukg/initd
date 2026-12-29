#!/usr/bin/env bash
set -euo pipefail

# Thin headless Ubuntu VM bootstrap & updater wrapper around `mise bootstrap`.
# Targets Ubuntu 24.04+ (e.g. exe.dev "exeuntu"). All shared mise runner logic
# lives in shared/lib/bootstrap.sh; declarative config lives in
# shared/configs/mise/.config/mise/config.vm.toml; bespoke VM hooks live in
# vm/hooks.sh.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED_DIR="${ROOT_DIR}/shared"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"
INITD_DEFAULT_ENV_SET="vm-personal"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

usage() {
  cat <<EOF
Usage: ${0##*/}
       ${0##*/} --update

Bootstrap or update a headless Ubuntu VM via mise bootstrap.

Options:
  --update    Update apt packages, tmux, mise tools, dotfiles, and hooks.
  -h, --help  Show this help.
EOF
}

ensure_supported_platform() {
  local id=""
  # shellcheck disable=SC1091
  [[ -f /etc/os-release ]] && id="$(. /etc/os-release && printf '%s' "${ID:-}")"
  if [[ "${id}" != "ubuntu" ]]; then
    log_error "vm/bootstrap.sh only supports Ubuntu (found: ${id:-unknown})."
    exit 1
  fi
  require_command apt-get "to install Ubuntu packages"
}

pre_update_platform() {
  log "Refreshing apt package metadata..."
  sudo apt-get -o DPkg::Lock::Timeout=300 update -q
}

post_update_platform() {
  log "Upgrading all Ubuntu packages..."
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 upgrade -y -q

  log "Removing obsolete apt packages..."
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 autoremove -y -q
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_mise_bootstrap_cli vm "$@"
fi
