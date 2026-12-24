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

Update apt packages, mise-managed tools, and initd links/hooks on a headless VM.

Runs:
  sudo apt-get update && sudo apt-get full-upgrade -y
  sudo apt-get autoremove -y
  vm/scripts/tmux-install.sh   (tmux's own release build; apt has 3.4)
  shared/lib/link.sh vm
  mise -C "${ROOT_DIR}" self-update --yes / trust / install --yes / upgrade --yes
  node shared/lib/dotnet-prune.mjs   (removes .NET runtimes no SDK uses)
  node shared/lib/claude-statusline.mjs & agy-statusline.mjs
  fisher update (when fish and fisher are installed)

Options:
  --from-bootstrap  Skip steps vm/bootstrap.sh just ran.
  -h, --help        Show this help.
EOF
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

  require_command apt-get "to update Ubuntu packages"

  log "Upgrading apt packages..."
  sudo apt-get -o DPkg::Lock::Timeout=300 update -q
  # confdef/confold: keep a locally edited config file (sshd_config, say)
  # instead of stopping at dpkg's "keep or replace?" prompt.
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade -y -q

  log "Removing obsolete packages..."
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 autoremove -y -q

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    # tmux comes from the tmux project's release builds, not apt (3.4) and not
    # mise (shim cost); see vm/scripts/tmux-install.sh. Not fatal.
    log "Updating tmux from its upstream release..."
    "${ROOT_DIR}/vm/scripts/tmux-install.sh" \
      || log_warn "tmux update failed; re-run vm/scripts/tmux-install.sh."
  fi

  # mise.run installs to ~/.local/bin; non-interactive ssh commands (e.g.
  # `ssh -t dev '~/.config/initd/vm/update.sh'`) or bash shells may omit it.
  prepend_local_bin

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools vm --self-update --from-bootstrap
  else
    update_shared_tools vm --self-update
  fi

  log_success "Machine update complete."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
