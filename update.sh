#!/usr/bin/env bash
set -euo pipefail

# Top-level updater: update.sh [macos|linux|vm]. Auto-detects macos/linux when omitted.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${ROOT_DIR}/bootstrap.sh" --update "$@"
