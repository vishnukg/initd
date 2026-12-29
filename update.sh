#!/usr/bin/env bash
set -euo pipefail

# Updates this machine: update.sh [macos|linux|vm], detected when not named.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${ROOT_DIR}/bootstrap.sh" --update "$@"
