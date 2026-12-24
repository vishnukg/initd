#!/usr/bin/env bash

# Headless VM managed symlinks. shared/managed-links.sh carries only the
# universal CLI configs (git, fish, mise, nvim, starship, tmux); desktop-side
# configs live in shared/desktop-managed-links.sh and are never sourced here,
# so new desktop links can never leak onto a VM.
#
# List desktop/macOS links as inactive so any machine previously linked with
# them drops those initd symlinks cleanly without touching user files.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing vm/managed-links.sh}"
: "${MANAGED_LINKS:?MANAGED_LINKS must be initialised by shared/managed-links.sh first}"

INACTIVE_MANAGED_LINKS+=(
  "${HOME}/.colima/_templates/default.yaml:${ROOT_DIR}/shared/configs/colima/.colima/_templates/default.yaml"
  "${HOME}/.config/ghostty:${ROOT_DIR}/shared/configs/ghostty/.config/ghostty"
  "${HOME}/.config/kitty:${ROOT_DIR}/shared/configs/kitty/.config/kitty"
  "${HOME}/.config/ghostty-dev-box.conf:${ROOT_DIR}/shared/configs/ghostty/dev-box.conf"
  "${HOME}/.ssh/config:${ROOT_DIR}/shared/configs/ssh/.ssh/config"
)
