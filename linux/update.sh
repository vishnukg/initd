#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/logging.sh"
# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/bootstrap.sh"

usage() {
  cat <<EOF
Usage: ${0##*/} [--from-bootstrap]

Update dnf packages, mise-managed tools, and initd links/hooks on Fedora.

Runs:
  sudo dnf upgrade --refresh --setopt=install_weak_deps=False -y
  sudo dnf autoremove -y
  linux/scripts/hyprmoncfg-install.sh   (upstream release rpm; not in any repo)
  sudo fwupdmgr refresh / update        (firmware; never reboots, only stages)
  shared/lib/link.sh linux
  mise -C "${ROOT_DIR}" self-update --yes / trust / install --yes / upgrade --yes
  node shared/lib/dotnet-prune.mjs      (removes .NET runtimes no SDK uses)
  node shared/lib/claude-statusline.mjs & agy-statusline.mjs
  fisher update (when fish and fisher are installed)
  linux/scripts/wallpapers.sh
  linux/setup.sh --firefox-only
  linux/scripts/ghostty-launcher.mjs

Options:
  --from-bootstrap  Skip steps linux/bootstrap.sh just ran.
  -h, --help        Show this help.
EOF
}

update_firmware() {
  # BIOS, SSD, dock and Thunderbolt firmware via LVFS. sudo, not polkit: the
  # dnf steps above already cached credentials, so no GUI prompt pops up.
  # --no-reboot-check matters: --assume-yes alone also answers "yes" to
  # fwupdmgr's restart-now prompt, so a UEFI capsule update would reboot the
  # machine mid-script. Without it the capsule is staged for the next boot.
  # fwupdmgr exits 2 for "nothing to do" (metadata fresh, no updates).
  if ! command -v fwupdmgr >/dev/null 2>&1; then
    log_warn "fwupdmgr not found; skipping firmware updates."
    return
  fi
  log "Checking firmware updates..."
  local status=0
  sudo fwupdmgr refresh >/dev/null 2>&1 || status=$?
  [[ "${status}" == 0 || "${status}" == 2 ]] || log_warn "Firmware metadata refresh failed (exit ${status}); using cached metadata."
  status=0
  sudo fwupdmgr update --assume-yes --no-reboot-check --no-unreported-check || status=$?
  case "${status}" in
    0) log_success "Firmware updated. A pending UEFI update applies on the next reboot." ;;
    2) log_success "Firmware already up to date." ;;
    *) log_warn "Firmware update failed (exit ${status}); see fwupdmgr get-updates." ;;
  esac
}

main() {
  local from_bootstrap=0
  if [[ "$#" -gt 0 ]]; then
    case "$1" in
      -h|--help) usage; return ;;
      --from-bootstrap)
        if [[ "$#" -ne 1 ]]; then
          log_error "--from-bootstrap does not accept additional arguments."
          usage >&2
          exit 1
        fi
        from_bootstrap=1
        ;;
      *) log_error "Unknown argument: $1"; usage >&2; exit 1 ;;
    esac
  fi

  require_command dnf "to update Fedora packages"

  log "Upgrading dnf packages..."
  sudo dnf upgrade --refresh --setopt=install_weak_deps=False -y

  log "Removing obsolete packages..."
  sudo dnf autoremove -y

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    # hyprmoncfg comes from its upstream release rpm, not a repo dnf upgrade
    # would see; see linux/scripts/hyprmoncfg-install.sh. Not fatal.
    log "Updating hyprmoncfg from its upstream release..."
    "${ROOT_DIR}/linux/scripts/hyprmoncfg-install.sh" \
      || log_warn "hyprmoncfg update failed; re-run linux/scripts/hyprmoncfg-install.sh."
  fi

  update_firmware

  # mise.run installs to ~/.local/bin; non-fish shells or SSH commands may omit it.
  prepend_local_bin

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools linux --self-update --from-bootstrap
  else
    update_shared_tools linux --self-update

    log "Updating wallpapers..."
    "${ROOT_DIR}/linux/scripts/wallpapers.sh"

    log "Refreshing Firefox configuration..."
    "${ROOT_DIR}/linux/setup.sh" --firefox-only

    log "Refreshing Ghostty desktop launcher..."
    run_node "${ROOT_DIR}/linux/scripts/ghostty-launcher.mjs"
  fi

  log_success "Machine update complete."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
