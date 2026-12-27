#!/usr/bin/env bash
set -euo pipefail

# Run platform + shared behavior tests (or all suites with `test.sh all`).
# Extra arguments are forwarded to `node --test`.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${ROOT_DIR}"

export INITD_TEST_TMUX="${INITD_TEST_TMUX:-1}"

target=""
case "${1:-}" in
  macos|mac) target=macos; shift ;;
  linux|vm|all) target="$1"; shift ;;
  *)
    case "$(uname -s)" in
      Darwin) target=macos ;;
      Linux) target=linux ;;
      *) target=all ;;
    esac
    ;;
esac

if [[ "${target}" == all ]]; then
  exec node --test "$@" 'tests/**/*.test.mjs'
fi
exec node --test "$@" "tests/${target}"/*.test.mjs tests/shared/*.test.mjs
