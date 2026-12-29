#!/usr/bin/env bash
set -euo pipefail

# Top-level dispatcher: hands off to this machine's <platform>/bootstrap.sh,
# which checks the platform and every other argument. Each platform directory
# is self-contained: delete one without touching the others.
# Also backs update.sh via `--update`.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

detect_platform() {
  local os_release="${INITD_OS_RELEASE:-/etc/os-release}" id
  id="$(uname -s)"
  if [[ "${id}" == Linux && -r "${os_release}" ]]; then
    # shellcheck disable=SC1090
    id="$(. "${os_release}" && printf '%s' "${ID:-Linux}")"
  fi
  case "${id}" in
    Darwin) echo macos ;;
    fedora) echo linux ;;
    ubuntu) echo vm ;;
    *)
      printf 'Unsupported OS: %s. initd supports macOS, Fedora and Ubuntu.\n' "${id}" >&2
      return 1
      ;;
  esac
}

main() {
  local update="" platform
  if [[ "${1:-}" == --update ]]; then
    update=1
    shift
  fi
  case "${1:-}" in
    macos|mac) platform=macos; shift ;;
    linux|vm) platform="$1"; shift ;;
    *) platform="$(detect_platform)" ;;
  esac
  exec "${ROOT_DIR}/${platform}/bootstrap.sh" ${update:+--update} "$@"
}

main "$@"
