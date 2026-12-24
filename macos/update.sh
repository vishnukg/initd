#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/logging.sh"
# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/bootstrap.sh"
# shellcheck disable=SC1091
source "${ROOT_DIR}/macos/brewfile.sh"
BREWFILE="${ROOT_DIR}/macos/Brewfile"
brewfile_tmp=""

usage() {
  cat <<EOF
Usage: ${0##*/} [--from-bootstrap]

Update machine-managed tools and converge initd links/hooks outside bootstrap.

Runs:
  brew update
  brew bundle --no-upgrade --file macos/Brewfile
  brew upgrade && brew cleanup
  shared/lib/link.sh macos
  mise -C "${ROOT_DIR}" trust / install --yes / upgrade --yes
  node shared/lib/dotnet-prune.mjs   (removes .NET runtimes no SDK uses)
  node shared/lib/claude-statusline.mjs & agy-statusline.mjs
  fisher update (when fish and fisher are installed)
  claude --version (so macOS scans a new Claude Code now, not at its first launch)
  brew bundle cleanup (report only — lists installs the Brewfile doesn't own)

Options:
  --from-bootstrap  Skip steps macos/bootstrap.sh just ran.
  -h, --help        Show this help.
EOF
}

ensure_homebrew_env() {
  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log_error "Homebrew is required at the Apple Silicon prefix /opt/homebrew. Run macos/bootstrap.sh first."
    exit 1
  fi

  eval "$(/opt/homebrew/bin/brew shellenv bash)"
}

# macOS scans a new binary the first time it runs, which held the first Claude
# launch after an upgrade for about 4 s. Running it here moves that wait into the
# update. `mise which`, not `mise exec claude-code@latest`: exec can resolve
# "latest" to a different version than the upgrade did, and installs it.
prescan_claude() {
  local claude_bin
  log "Running Claude Code once so macOS scans it now..."
  if ! claude_bin="$(mise -C "${ROOT_DIR}" which claude)" || ! "${claude_bin}" --version; then
    log_warn "Could not run Claude Code; its next launch may be slow while macOS scans it."
  fi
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

  ensure_homebrew_env

  log "Updating Homebrew metadata..."
  brew update

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    brewfile_tmp="$(mktemp)"
    trap 'rm -f "${brewfile_tmp}" "${brewfile_tmp}.tmp"' EXIT
    prepare_brewfile

    log "Installing any new Brewfile entries..."
    # --no-upgrade: the brew upgrade below already upgrades everything once.
    brew bundle --no-upgrade --file "${brewfile_tmp}"
  fi

  log "Upgrading Homebrew formulae and casks..."
  brew upgrade

  log "Cleaning old Homebrew versions..."
  brew cleanup

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools macos --from-bootstrap
  else
    update_shared_tools macos
  fi

  prescan_claude

  # Report only: surfaces packages installed outside the Brewfile so the machine
  # and the curated list don't silently drift. Apply with `--force` by hand.
  log "Checking for packages the Brewfile doesn't own..."
  brew bundle cleanup --file "${ROOT_DIR}/macos/Brewfile" || true

  log_success "Machine update complete."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
