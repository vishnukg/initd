#!/usr/bin/env bash
set -euo pipefail

# Thin Fedora Workstation bootstrap & updater wrapper around `mise bootstrap`.
# All shared mise runner logic lives in shared/lib/bootstrap.sh; declarative
# config lives in shared/configs/mise/.config/mise/config.linux.toml; bespoke
# Fedora/Hyprland hooks live in linux/hooks.sh and linux/setup-apps.mjs.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
SHARED_DIR="${ROOT_DIR}/shared"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

usage() {
  cat <<EOF
Usage: ${0##*/} [personal|work]
       ${0##*/} --update

Bootstrap or update Fedora Workstation (Hyprland) via mise bootstrap.

Options:
  personal    Bootstrap or switch this machine to the linux-personal env set.
  work        Bootstrap or switch this machine to the linux-work env set.
  --update    Update dnf packages, firmware, hyprmoncfg, mise tools, dotfiles, and hooks.
  -h, --help  Show this help.
EOF
}

ensure_supported_platform() {
  if [[ ! -f /etc/fedora-release ]]; then
    log_error "linux/bootstrap.sh only supports Fedora."
    exit 1
  fi
  require_command dnf "to install Fedora packages"
}

post_update_platform() {
  log "Removing obsolete dnf packages..."
  sudo dnf autoremove -y

  "${LINUX_DIR}/hooks.sh" firmware
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_mise_bootstrap_cli linux "$@"
fi
