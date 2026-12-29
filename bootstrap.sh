#!/usr/bin/env bash
set -euo pipefail

# Top-level dispatcher: hands off to the platform bootstrap named on the
# command line, or detects one from the OS when none is given. Each platform
# directory is self-contained — delete one without touching the others.
# Also backs update.sh via `--update`.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  local prog="$1" profile=" [personal|work]" profile_help="; optional personal|work profile"
  # An update keeps the profile the machine already has.
  if [[ "${prog}" == update.sh ]]; then profile="" profile_help=""; fi
  cat <<EOF
Usage: ${prog} [macos${profile} | linux | vm]

  macos   macOS on Apple Silicon (alias: mac)${profile_help}
  linux   Fedora Workstation desktop (Hyprland)
  vm      headless Ubuntu dev box, e.g. exe.dev

With no platform, macOS runs macos and Linux runs linux. A headless Ubuntu
VM must be named: both are Linux, so the OS alone can't tell them apart.
EOF
}

main() {
  local mode=bootstrap prog="bootstrap.sh"
  if [[ "${1:-}" == --update ]]; then
    mode=update
    prog="update.sh"
    shift
  fi

  local os target expected
  os="$(uname -s)"

  case "${1:-}" in
    -h|--help) usage "${prog}"; return ;;
    macos|mac) target=macos; expected=Darwin ;;
    linux) target=linux; expected=Linux ;;
    vm) target=vm; expected=Linux ;;
    "")
      case "${os}" in
        Darwin) target=macos ;;
        Linux) target=linux ;;
        *)
          printf 'Unsupported OS: %s. initd supports macOS (Darwin) and Linux.\n' "${os}" >&2
          exit 1
          ;;
      esac
      expected="${os}"
      ;;
    *)
      printf 'Unknown platform: %s\n\n' "$1" >&2
      usage "${prog}" >&2
      exit 1
      ;;
  esac

  local extra_arg=""
  if [[ "$#" -eq 2 && "${mode}" == bootstrap && "${target}" == macos && ( "$2" == personal || "$2" == work ) ]]; then
    extra_arg="$2"
  elif [[ "$#" -gt 1 ]]; then
    printf 'Unexpected argument: %s\n\n' "$2" >&2
    usage "${prog}" >&2
    exit 1
  fi

  # Catch the obvious mix-up before any installs: running the macOS bootstrap
  # on Linux, or a Linux one on a Mac. Fedora vs Ubuntu is checked by the
  # platform bootstraps themselves (ensure_supported_platform).
  if [[ "${os}" != "${expected}" ]]; then
    printf "'%s' needs %s, but this machine is %s.\n" "${target}" "${expected}" "${os}" >&2
    exit 1
  fi

  if [[ "${mode}" == update ]]; then
    exec "${ROOT_DIR}/${target}/bootstrap.sh" --update
  fi
  if [[ -n "${extra_arg}" ]]; then
    exec "${ROOT_DIR}/${target}/bootstrap.sh" "${extra_arg}"
  fi
  exec "${ROOT_DIR}/${target}/bootstrap.sh"
}

main "$@"
