#!/usr/bin/env bash

# Cross-platform desktop symlinks (terminals and the laptop's dev-box client
# config). Sourced by desktop platforms (macos/managed-links.sh,
# linux/managed-links.sh) and omitted by headless ones (vm/managed-links.sh),
# so new desktop configs can never leak onto a headless VM.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing shared/desktop-managed-links.sh}"
: "${MANAGED_LINKS:?MANAGED_LINKS must be initialised by shared/managed-links.sh first}"

MANAGED_LINKS+=(
  "${HOME}/.config/ghostty:${ROOT_DIR}/shared/configs/ghostty/.config/ghostty"
  "${HOME}/.config/kitty:${ROOT_DIR}/shared/configs/kitty/.config/kitty"
)

# The exe.dev dev box - SSH client config and Ghostty as its terminal:
# personal desktop machines only. A work machine gets nothing dev-box related
# and keeps its own ~/.ssh/config untouched. "Personal" is the email
# git-profile.mjs wrote into local.gitconfig, so bootstraps set the Git
# profile BEFORE linking.
desktop_personal_links=(
  "${HOME}/.ssh/config:${ROOT_DIR}/shared/configs/ssh/.ssh/config"
  "${HOME}/.config/ghostty-dev-box.conf:${ROOT_DIR}/shared/configs/ghostty/dev-box.conf"
)
if [[ "${INITD_PROFILE:-$(initd_profile)}" == personal ]]; then
  MANAGED_LINKS+=("${desktop_personal_links[@]}")
else
  INACTIVE_MANAGED_LINKS+=("${desktop_personal_links[@]}")
fi
unset desktop_personal_links
