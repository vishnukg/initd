#!/usr/bin/env bash

# Linux managed symlinks: cross-platform desktop configs plus Wayland/Hyprland
# entries appended to the shared MANAGED_LINKS array.

: "${ROOT_DIR:?ROOT_DIR must be set before sourcing linux/managed-links.sh}"
: "${MANAGED_LINKS:?MANAGED_LINKS must be initialised by shared/managed-links.sh first}"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/desktop-managed-links.sh"

# Colima is macOS-only; earlier runs linked it via shared/managed-links.sh.
# Retire the symlink on existing Linux machines without touching user files.
INACTIVE_MANAGED_LINKS+=(
  "${HOME}/.colima/_templates/default.yaml:${ROOT_DIR}/shared/configs/colima/.colima/_templates/default.yaml"
)

MANAGED_LINKS+=(
  "${HOME}/.config/hypr:${ROOT_DIR}/linux/configs/hypr"
  "${HOME}/.config/hyprmoncfg:${ROOT_DIR}/linux/configs/hyprmoncfg"
  "${HOME}/.config/quickshell:${ROOT_DIR}/linux/configs/quickshell"
  "${HOME}/.config/rofi:${ROOT_DIR}/linux/configs/rofi"
  "${HOME}/.config/dunst:${ROOT_DIR}/linux/configs/dunst"
  "${HOME}/.config/fontconfig:${ROOT_DIR}/linux/configs/fontconfig"
  "${HOME}/.config/gtk-3.0:${ROOT_DIR}/linux/configs/gtk-3.0"
  "${HOME}/.config/gtk-4.0:${ROOT_DIR}/linux/configs/gtk-4.0"
  # WhatsApp Web as a Brave app window (no Linux client exists); rofi lists it.
  "${HOME}/.local/share/applications/whatsapp.desktop:${ROOT_DIR}/linux/configs/applications/whatsapp.desktop"
  # A real unit, not a drop-in: a oneshot no-op that hyprland.lua starts from
  # its autostart block so graphical-session.target is reached under Hyprland
  # the way it is under GNOME. Nothing enables it; hyprland.lua starts it.
  "${HOME}/.config/systemd/user/initd-hyprland-session.service:${ROOT_DIR}/linux/configs/systemd/user/initd-hyprland-session.service"
  # Drop-in that makes the packaged hyprmoncfgd unit Hyprland-only; the
  # start ordering itself is done by setup.sh (add-wants graphical-session).
  "${HOME}/.config/systemd/user/hyprmoncfgd.service.d:${ROOT_DIR}/linux/configs/systemd/user/hyprmoncfgd.service.d"
  # Night light: hyprsunset as a unit, plus the 07:00/19:00 schedule that starts
  # and stops it. setup.sh enables the schedule timer and oneshot.
  "${HOME}/.config/systemd/user/night-light.service:${ROOT_DIR}/linux/configs/systemd/user/night-light.service"
  "${HOME}/.config/systemd/user/night-light-schedule.service:${ROOT_DIR}/linux/configs/systemd/user/night-light-schedule.service"
  "${HOME}/.config/systemd/user/night-light-schedule.timer:${ROOT_DIR}/linux/configs/systemd/user/night-light-schedule.timer"
  # Quickshell (bar, notifications, panels) as a restartable unit; setup.sh
  # enables it into graphical-session.target.
  "${HOME}/.config/systemd/user/initd-quickshell.service:${ROOT_DIR}/linux/configs/systemd/user/initd-quickshell.service"
  # Hourly wallpaper rotation (skipped unless rotation is on); setup.sh enables the timer.
  "${HOME}/.config/systemd/user/initd-wallpaper-rotate.service:${ROOT_DIR}/linux/configs/systemd/user/initd-wallpaper-rotate.service"
  "${HOME}/.config/systemd/user/initd-wallpaper-rotate.timer:${ROOT_DIR}/linux/configs/systemd/user/initd-wallpaper-rotate.timer"
)

# Berkeley Mono — licensed font, gitignored (see .gitignore). shared/fonts/ is
# a clone of the PRIVATE vishnukg/fonts repo, synced by shared/lib/fonts.sh
# earlier in bootstrap; the link is skipped on machines where that sync could
# not run (no gh auth, no access to the repo).
# fontconfig scans ~/.local/share/fonts recursively.
font_link="${HOME}/.local/share/fonts/berkeley-mono:${ROOT_DIR}/shared/fonts/berkeley-mono"
if [[ -d "${ROOT_DIR}/shared/fonts/berkeley-mono" ]]; then
  MANAGED_LINKS+=("${font_link}")
else
  INACTIVE_MANAGED_LINKS+=("${font_link}")
fi
unset font_link
