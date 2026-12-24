#!/usr/bin/env bash

# Source of truth for universal CLI managed symlinks (shared across macOS,
# Linux desktop, and headless VM). Desktop-only shared entries live in
# shared/desktop-managed-links.sh; OS-specific entries are appended in
# <platform>/managed-links.sh.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing shared/managed-links.sh}"

# Format: "home path:repo path".
# Universal CLI configs only. Add desktop-shared entries in
# shared/desktop-managed-links.sh and OS-only entries in <platform>/managed-links.sh.
# ~/.gitconfig points at the single base config; the machine-local email/overrides
# live in shared/configs/git/local.gitconfig (gitignored), included from gitconfig.
MANAGED_LINKS=(
  "${HOME}/.gitconfig:${ROOT_DIR}/shared/configs/git/gitconfig"
  "${HOME}/.config/fish:${ROOT_DIR}/shared/configs/fish/.config/fish"
  "${HOME}/.config/mise:${ROOT_DIR}/shared/configs/mise/.config/mise"
  "${HOME}/.config/nvim:${ROOT_DIR}/shared/configs/nvim/.config/nvim"
  "${HOME}/.config/starship.toml:${ROOT_DIR}/shared/configs/starship/.config/starship.toml"
  "${HOME}/.config/tmux:${ROOT_DIR}/shared/configs/tmux/.config/tmux"
)

# Links gated off by the active profile or platform (e.g. personal-only configs
# on a work machine, or retired links on Linux/VM). link.mjs removes any of
# these still pointing at their initd target while leaving user files alone.
INACTIVE_MANAGED_LINKS=()

# Compute profile once so desktop/platform manifests share the result without
# re-invoking git config.
# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/profile.sh"
INITD_PROFILE="$(initd_profile)"
