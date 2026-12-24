#!/usr/bin/env bash

# macOS managed symlinks: cross-platform desktop configs plus macOS-only
# entries appended to the shared MANAGED_LINKS array.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing macos/managed-links.sh}"
: "${MANAGED_LINKS:?MANAGED_LINKS must be initialised by shared/managed-links.sh first}"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/desktop-managed-links.sh"

MANAGED_LINKS+=(
  "${HOME}/.colima/_templates/default.yaml:${ROOT_DIR}/shared/configs/colima/.colima/_templates/default.yaml"
)

# Commit signing through 1Password, personal machines only — gated directly on
# INITD_PROFILE. The shared gitconfig includes this path; on a work machine it
# is never linked, so git skips the include. On personal -> work, also retire
# the 1Password SSH agent socket link if link.sh runs without a full bootstrap.
signing_link="${HOME}/.config/git/signing.gitconfig:${ROOT_DIR}/macos/configs/git/signing.gitconfig"
onepassword_sock="${HOME}/.1password/agent.sock:${HOME}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
if [[ "${INITD_PROFILE:-$(initd_profile)}" == personal ]]; then
  MANAGED_LINKS+=("${signing_link}")
else
  INACTIVE_MANAGED_LINKS+=("${signing_link}" "${onepassword_sock}")
fi
unset signing_link onepassword_sock

# NOTE: fonts (shared/fonts/) are deliberately NOT managed links on macOS —
# CoreText refuses to register a font reached through a symlink (directory or
# file; verified). macos/bootstrap.sh:ensure_local_fonts copies them instead.
