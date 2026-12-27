#!/usr/bin/env bash
set -euo pipefail

# Linux system tweaks and config glue that don't fit static symlinks:
#   - Fonts & icons (FiraCode Nerd Font, Symbols Nerd Font, MoreWaita)
#   - Root-owned system drop-ins and fixes (unused daemons, ZRAM zstd, sysctls,
#     journald cap, DNF5 parallel downloads, clamshell lid, USB wakeup, Wi-Fi
#     power save, initramfs Bluetooth, firewalld zone, video/i2c access)
#   - Hyprland user units, gsettings (GTK/portal/keyboard/blueman), and desktop
#     app setup (Firefox, Brave, Ghostty via linux/setup-apps.mjs)
#
# Safe to re-run. Static symlinks are handled by shared/lib/link.mjs linux.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
CONFIGS_DIR="${LINUX_DIR}/configs"
SCRIPTS_DIR="${LINUX_DIR}/scripts"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/bootstrap.sh"

# Standalone runs from bash/SSH may omit ~/.local/bin (where mise.run installs).
prepend_local_bin

# ── Shared helper for root-owned /etc drop-ins ────────────────────────────────
# Copies src to dst only when it differs (so configured re-runs need no sudo).
# Returns 0 if installed/updated, 1 if already identical. A failed install exits:
# callers test this with `if`, which would read it as "already identical".
install_etc_file() {
  local mode="$1" src="$2" dst="$3"
  cmp -s "${src}" "${dst}" && return 1
  sudo install -D -m "${mode}" "${src}" "${dst}" \
    || { log_error "Could not install ${dst} — check sudo access."; exit 1; }
}

# ── Fonts & icon theme ────────────────────────────────────────────────────────
install_nerd_font() (
  local label="$1" folder="$2" zip="$3"
  local font_dir="${HOME}/.local/share/fonts/${folder}"

  if ls "${font_dir}"/*.ttf >/dev/null 2>&1; then
    log_success "${label} already installed."
    return
  fi

  require_command curl "to download Nerd Fonts"
  require_command unzip "to extract Nerd Fonts"

  mkdir -p "${font_dir}"
  local archive
  archive="$(mktemp "${TMPDIR:-/tmp}/initd-font.XXXXXX")"
  trap 'rm -f "${archive}"' EXIT
  log "Downloading ${label}..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/${zip}" \
    -o "${archive}"
  unzip -q -o "${archive}" "*.ttf" -d "${font_dir}"
  fc-cache -f "${font_dir}" >/dev/null
  log_success "${label} installed."
)

install_morewaita_icon_theme() (
  # MoreWaita extends Adwaita with crisp third-party app icons (per-user, no sudo).
  local icon_dir="${HOME}/.local/share/icons/MoreWaita"

  if [[ -f "${icon_dir}/index.theme" ]]; then
    log_success "MoreWaita icon theme already installed."
    return
  fi

  require_command curl "to download MoreWaita icon theme"
  require_command tar "to extract MoreWaita icon theme"

  local staging
  staging="$(mktemp -d "${TMPDIR:-/tmp}/initd-morewaita.XXXXXX")"
  trap 'rm -rf "${staging}"' EXIT
  log "Downloading MoreWaita icon theme..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/somepaulo/MoreWaita/archive/refs/heads/main.tar.gz" \
    -o "${staging}/morewaita.tar.gz"
  tar -xzf "${staging}/morewaita.tar.gz" -C "${staging}"
  mkdir -p "${HOME}/.local/share/icons"
  rm -rf "${icon_dir}"
  mv "${staging}/MoreWaita-main" "${icon_dir}"
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "${icon_dir}" >/dev/null 2>&1 || true
  fi
  log_success "MoreWaita icon theme installed."
)

# ── System fixes ──────────────────────────────────────────────────────────────
disable_unused_daemons() {
  # Idle background daemons unused on this hardware. Checked first so sudo only
  # runs when something actually needs disabling/masking. Kept on purpose:
  # crond (Brave cron), sssd, intel_lpmd, thermald, tuned.
  local unit state to_disable=() to_mask=()
  for unit in ModemManager.service \
              abrtd.service abrt-journal-core.service abrt-oops.service \
              abrt-xorg.service abrt-vmcore.service \
              rsyslog.service \
              NetworkManager-wait-online.service \
              stratisd.service \
              switcheroo-control.service \
              mdmonitor.service raid-check.timer \
              atd.service; do
    [[ "$(systemctl show -p LoadState --value "${unit}" 2>/dev/null)" == loaded ]] || continue
    state="$(systemctl is-enabled "${unit}" 2>/dev/null || true)"
    if [[ "${state}" == static ]]; then
      to_mask+=("${unit}")
    elif [[ ! "${state}" =~ ^(disabled|masked)$ ]] || systemctl is-active --quiet "${unit}"; then
      to_disable+=("${unit}")
    fi
  done

  # packagekit is D-Bus system-activated (~150 MB); masking blocks activation.
  if [[ "$(systemctl is-enabled packagekit.service 2>/dev/null || true)" != masked ]] \
      && [[ "$(systemctl show -p LoadState --value packagekit.service 2>/dev/null)" == loaded ]]; then
    to_mask+=(packagekit.service)
  fi

  if [[ "${#to_disable[@]}" -eq 0 && "${#to_mask[@]}" -eq 0 ]]; then
    log_success "Unused daemons already disabled."
    return
  fi
  if [[ "${#to_disable[@]}" -gt 0 ]]; then
    log "Disabling unused daemons: ${to_disable[*]}"
    sudo systemctl disable --now "${to_disable[@]}" >/dev/null 2>&1
    log_success "Disabled ${#to_disable[@]} unused daemon(s)."
  fi
  if [[ "${#to_mask[@]}" -gt 0 ]]; then
    log "Masking static unused daemons: ${to_mask[*]}"
    sudo systemctl mask --now "${to_mask[@]}" >/dev/null 2>&1
    log_success "Masked ${#to_mask[@]} static unused daemon(s)."
  fi
}

configure_zram() {
  if install_etc_file 0644 "${CONFIGS_DIR}/zram/zram-generator.conf" \
      "${ZRAM_CONF_TARGET:-/etc/systemd/zram-generator.conf}"; then
    sudo systemctl daemon-reload
    log_success "ZRAM configured (zstd, full RAM); applies on next boot."
  else
    log_success "ZRAM already configured (zstd, full RAM)."
  fi
}

configure_sysctl() {
  local sysctl_target="${SYSCTL_DROPIN_DIR:-/etc/sysctl.d}/90-initd.conf"
  local modules_target="${MODULES_LOAD_DIR:-/etc/modules-load.d}/90-initd-bbr.conf"
  local changed=0
  if install_etc_file 0644 "${CONFIGS_DIR}/modules-load/90-initd-bbr.conf" "${modules_target}"; then changed=1; fi
  if install_etc_file 0644 "${CONFIGS_DIR}/sysctl/90-initd.conf" "${sysctl_target}"; then changed=1; fi
  if [[ "${changed}" -eq 0 ]]; then
    log_success "Kernel sysctls already configured (ZRAM VM, NVMe writeback, inotify, BBR)."
    return
  fi
  sudo modprobe sch_fq >/dev/null 2>&1 || true
  sudo modprobe tcp_bbr >/dev/null 2>&1 || true
  sudo /usr/lib/systemd/systemd-sysctl "${sysctl_target}"
  log_success "Kernel sysctls applied (ZRAM VM, NVMe writeback, inotify, BBR)."
}

configure_journald() {
  if install_etc_file 0644 "${CONFIGS_DIR}/journald/90-initd.conf" \
      "${JOURNALD_DROPIN_DIR:-/etc/systemd/journald.conf.d}/90-initd.conf"; then
    sudo systemctl restart systemd-journald.service
    sudo journalctl --vacuum-size=250M --vacuum-time=2weeks >/dev/null 2>&1 || true
    log_success "journald capped at 250M / 2 weeks and vacuumed."
  else
    log_success "journald already capped (250M, 2 weeks)."
  fi
}

configure_dnf() {
  if install_etc_file 0644 "${CONFIGS_DIR}/dnf/90-initd.conf" \
      "${DNF_DROPIN_DIR:-/etc/dnf/libdnf5.conf.d}/90-initd.conf"; then
    log_success "DNF5 configured for 10 parallel downloads."
  else
    log_success "DNF5 already configured (10 parallel downloads)."
  fi
}

configure_lid_switch() {
  # SIGHUP reloads logind without tearing down active graphical sessions.
  if install_etc_file 0644 "${CONFIGS_DIR}/logind/initd-lid-switch.conf" \
      "${LOGIND_DROPIN_DIR:-/etc/systemd/logind.conf.d}/initd-lid-switch.conf"; then
    sudo systemctl kill -s HUP systemd-logind.service
    log_success "Lid close on external power no longer suspends."
  else
    log_success "Lid switch already ignored on external power (clamshell)."
  fi
}

configure_wakeup_sources() {
  if install_etc_file 0644 "${CONFIGS_DIR}/udev/90-initd-wakeup.rules" \
      "${UDEV_RULES_DIR:-/etc/udev/rules.d}/90-initd-wakeup.rules"; then
    sudo udevadm control --reload
    sudo udevadm trigger --action=add --subsystem-match=usb --attr-match=bDeviceClass=09 --sysname-match='usb[0-9]*'
    log_success "Plugging in the monitor now wakes the laptop."
  else
    log_success "Plugging in a USB device already wakes the laptop from sleep."
  fi
}

configure_wifi_powersave() {
  local script_target="${NM_DISPATCHER_DIR:-/etc/NetworkManager/dispatcher.d}/90-initd-wifi-powersave"
  local rule_target="${UDEV_RULES_DIR:-/etc/udev/rules.d}/90-initd-wifi-powersave.rules"
  local changed=0
  if install_etc_file 0755 "${CONFIGS_DIR}/networkmanager/90-initd-wifi-powersave" "${script_target}"; then changed=1; fi
  if install_etc_file 0644 "${CONFIGS_DIR}/udev/90-initd-wifi-powersave.rules" "${rule_target}"; then changed=1; fi
  if [[ "${changed}" -eq 0 ]]; then
    log_success "Wi-Fi power save already follows AC (off plugged in, on on battery)."
    return
  fi
  sudo udevadm control --reload
  sudo "${script_target}" apply
  log_success "Wi-Fi power save now follows AC."
}

configure_initramfs_bluetooth() {
  if install_etc_file 0644 "${CONFIGS_DIR}/dracut/initd-bluetooth.conf" \
      "${DRACUT_DROPIN_DIR:-/etc/dracut.conf.d}/initd-bluetooth.conf"; then
    sudo dracut -f --regenerate-all
    log_success "Bluetooth keyboards work at the LUKS passphrase prompt."
  else
    log_success "Initramfs already includes Bluetooth (keyboard at the LUKS prompt)."
  fi
}

configure_firewall() {
  # Close FedoraWorkstation's wide 1025-65535 opening and keep only mDNS and
  # AirPlay RAOP (UDP 6001-6129). Applied to permanent + runtime separately to
  # avoid --reload dropping Docker's runtime zone state; one option per call.
  if ! command -v firewall-cmd >/dev/null 2>&1 || ! firewall-cmd --state >/dev/null 2>&1; then
    log_warn "firewalld is not running; skipping the firewall zone."
    return
  fi
  local zone rule action kind value scope current present changed=0
  zone="$(firewall-cmd --get-default-zone)"
  local -a rules=(
    "remove port 1025-65535/tcp"
    "remove port 1025-65535/udp"
    "add service mdns"
    "add port 6001-6129/udp"
  )
  for scope in permanent runtime; do
    local -a target=(--zone="${zone}")
    [[ "${scope}" == permanent ]] && target+=(--permanent)
    current=" $(firewall-cmd "${target[@]}" --list-ports) $(firewall-cmd "${target[@]}" --list-services) "
    for rule in "${rules[@]}"; do
      read -r action kind value <<<"${rule}"
      present=no
      [[ "${current}" == *" ${value} "* ]] && present=yes
      [[ "${action}" == remove && "${present}" == no ]] && continue
      [[ "${action}" == add && "${present}" == yes ]] && continue
      log "Firewall (${zone}, ${scope}): ${action} ${kind} ${value}"
      sudo firewall-cmd "${target[@]}" --"${action}-${kind}=${value}" >/dev/null
      changed=1
    done
  done
  if [[ "${changed}" -eq 1 ]]; then
    log_success "Firewall: ports above 1024 closed; mDNS and AirPlay (UDP 6001-6129) allowed."
  else
    log_success "Firewall already closed above 1024 (mDNS and AirPlay allowed)."
  fi
}

# ── Hyprland session & user units ─────────────────────────────────────────────
check_hyprland_session() {
  if [[ -f /usr/share/wayland-sessions/hyprland.desktop ]]; then
    log_success "Hyprland session available at the login screen."
  else
    log_warn "No /usr/share/wayland-sessions/hyprland.desktop — is the hyprland package installed?"
  fi
}

mask_desktop_user_units() {
  # Upstream hypridle/hyprpaper units race hyprland.lua's autostart and run in
  # GNOME; at-spi-dbus-bus is disabled to save ~15 MB / 2 processes.
  local unit
  for unit in hypridle.service hyprpaper.service at-spi-dbus-bus.service; do
    if [[ "$(systemctl --user is-enabled "${unit}" 2>/dev/null)" == "masked" ]]; then
      log_success "${unit} already masked."
    else
      systemctl --user mask "${unit}" >/dev/null 2>&1
      systemctl --user stop "${unit}" >/dev/null 2>&1 || true
      log_success "Masked ${unit}."
    fi
  done
}

configure_user_units() {
  systemctl --user daemon-reload

  # Wire hyprmoncfgd to graphical-session.target (Hyprland-only via drop-in),
  # rather than its packaged default.target.
  if ! command -v hyprmoncfgd >/dev/null 2>&1; then
    log_warn "hyprmoncfgd not found; skipping monitor profile service."
  else
    local wants="${HOME}/.config/systemd/user/graphical-session.target.wants/hyprmoncfgd.service"
    local default_want="${HOME}/.config/systemd/user/default.target.wants/hyprmoncfgd.service"
    if [[ -L "${wants}" && ! -e "${default_want}" ]]; then
      log_success "hyprmoncfgd already wired to graphical-session.target."
    else
      [[ -e "${default_want}" ]] && systemctl --user disable hyprmoncfgd.service >/dev/null 2>&1
      systemctl --user add-wants graphical-session.target hyprmoncfgd.service >/dev/null 2>&1
      log_success "hyprmoncfgd wired to graphical-session.target (Hyprland-only)."
    fi
    systemctl --user start hyprmoncfgd.service >/dev/null 2>&1 || true
  fi

  # Night-light schedule (07:00/19:00) + immediate check for current window.
  systemctl --user enable --now night-light-schedule.timer >/dev/null 2>&1
  systemctl --user enable night-light-schedule.service >/dev/null 2>&1
  systemctl --user start night-light-schedule.service >/dev/null 2>&1 || true
  log_success "Night-light schedule enabled (warm 19:00-07:00)."

  # Quickshell bar (not started here: SSH/TTY has no Wayland display).
  systemctl --user enable initd-quickshell.service >/dev/null 2>&1
  log_success "Quickshell unit enabled (restarts on failure)."

  # Wallpaper link + hourly rotation timer.
  run_node "${SCRIPTS_DIR}/wallpaper.mjs" ensure
  systemctl --user enable --now initd-wallpaper-rotate.timer >/dev/null 2>&1
  log_success "Wallpaper link in place; hourly rotation timer enabled."
}

# ── Desktop gsettings & device permissions ────────────────────────────────────
apply_gsettings_theme() {
  if ! command -v gsettings >/dev/null 2>&1; then
    log_warn "gsettings not available — skipping theme sync."
    return
  fi
  local icon_theme="Adwaita" cursor_theme="Adwaita"
  if [[ -f "${HOME}/.local/share/icons/MoreWaita/index.theme" || -f /usr/share/icons/MoreWaita/index.theme ]]; then
    icon_theme="MoreWaita"
  fi
  if [[ -f /usr/share/icons/breeze_cursors/index.theme ]]; then
    cursor_theme="breeze_cursors"
  fi
  if ! {
    gsettings set org.gnome.desktop.interface gtk-theme "adw-gtk3-dark" \
      && gsettings set org.gnome.desktop.interface icon-theme "${icon_theme}" \
      && gsettings set org.gnome.desktop.interface color-scheme "prefer-dark" \
      && gsettings set org.gnome.desktop.interface cursor-theme "${cursor_theme}" \
      && gsettings set org.gnome.desktop.interface cursor-size 24 \
      && gsettings set org.gnome.desktop.interface font-name "Inter 11" \
      && gsettings set org.gnome.desktop.interface document-font-name "Inter 12" \
      && gsettings set org.gnome.desktop.interface monospace-font-name "FiraCode Nerd Font 11" \
      && gsettings set org.gnome.desktop.interface font-antialiasing "grayscale" \
      && gsettings set org.gnome.desktop.interface font-hinting "none" \
      && gsettings set org.gnome.desktop.interface font-rgba-order "rgb"
  } 2>/dev/null; then
    log_warn "gsettings could not write theme settings (no D-Bus session?) — skipping; re-run linux/setup.sh inside a desktop session."
    return
  fi
  # Best-effort GNOME 47+ accent-color (blue matches Theme.qml / GTK CSS).
  gsettings set org.gnome.desktop.interface accent-color "blue" 2>/dev/null || true
  log_success "gsettings theme and fonts synced (MoreWaita/Adwaita, grayscale AA, unhinted)."
}

apply_gsettings_keyboard() {
  if ! command -v gsettings >/dev/null 2>&1; then
    log_warn "gsettings not available — skipping keyboard sync."
    return
  fi
  if ! {
    gsettings set org.gnome.desktop.input-sources xkb-options "['ctrl:nocaps']" \
      && gsettings set org.gnome.desktop.peripherals.keyboard delay 225 \
      && gsettings set org.gnome.desktop.peripherals.keyboard repeat-interval 28
  } 2>/dev/null; then
    log_warn "gsettings could not write keyboard settings (no D-Bus session?) — skipping; re-run linux/setup.sh inside a desktop session."
    return
  fi
  log_success "gsettings keyboard synced (ctrl:nocaps, delay 225, interval 28ms)."
}

configure_blueman_headless() {
  # Quickshell owns Bluetooth UI; keep blueman-applet as the pairing agent
  # while disabling all 3 tray plugins (ShowConnected pulls StatusIcon back).
  if ! command -v gsettings >/dev/null 2>&1 \
      || ! gsettings list-schemas 2>/dev/null | grep -qx org.blueman.general; then
    log_warn "blueman gsettings schema not available — skipping tray icon disable."
    return
  fi
  local plugins plugin missing=()
  plugins="$(gsettings get org.blueman.general plugin-list 2>/dev/null)" || {
    log_warn "Could not read blueman gsettings — skipping tray icon disable."
    return
  }
  for plugin in StatusIcon ShowConnected StatusNotifierItem; do
    [[ "${plugins}" == *"'!${plugin}'"* ]] || missing+=("'!${plugin}'")
  done
  if [[ ${#missing[@]} -eq 0 ]]; then
    log_success "blueman runs headless (tray plugins disabled)."
    return
  fi
  local joined
  joined="$(IFS=,; echo "${missing[*]}")"
  joined="${joined//,/, }"
  if [[ "${plugins}" == *"[]" ]]; then
    plugins="[${joined}]"
  else
    plugins="${plugins%]}, ${joined}]"
  fi
  if ! gsettings set org.blueman.general plugin-list "${plugins}" 2>/dev/null; then
    log_warn "gsettings could not update blueman settings (no D-Bus session?) — skipping; re-run linux/setup.sh inside a desktop session."
    return
  fi
  if pgrep -x blueman-applet >/dev/null 2>&1; then
    sleep 1
    pkill -x blueman-tray 2>/dev/null || true
  fi
  log_success "blueman tray disabled; blueman-applet stays as the pairing agent."
}

add_user_to_video_group() {
  local account_name="${USER:-$(id -un)}"
  if id -nG "${account_name}" | grep -qw video; then
    log_success "User already in video group (backlight control)."
    return
  fi
  log "Adding ${account_name} to video group (brightness keys)..."
  sudo usermod -aG video "${account_name}"
  log_warn "Log out and back in for the video group to take effect."
}

grant_i2c_access() {
  local glob="${I2C_DEV_GLOB:-/dev/i2c-*}" rules="${UDEV_SYSTEM_RULES_DIR:-/usr/lib/udev/rules.d}" dev devices=()
  for dev in ${glob}; do [[ -e "${dev}" ]] && devices+=("${dev}"); done
  if [[ ${#devices[@]} -eq 0 ]]; then
    log_success "No i2c devices to grant (nothing to do)."
    return
  fi
  for dev in "${devices[@]}"; do
    if [[ -w "${dev}" ]]; then
      log_success "i2c devices already accessible (external monitor brightness)."
      return
    fi
  done
  if [[ ! -f "${rules}/60-ddcutil-i2c.rules" ]]; then
    log_warn "ddcutil's udev rule is missing; external monitor brightness needs the ddcutil package."
    return
  fi
  log "Applying ddcutil's udev rule to the i2c devices (external monitor brightness)..."
  sudo udevadm trigger --subsystem-match=i2c-dev --action=add
  log_success "i2c devices granted to the seat user; no reboot needed."
}

usage() {
  cat <<EOF
Usage: ${0##*/} [--firefox-only | --brave-only]

Apply Linux system tweaks and managed configuration.

Options:
  --brave-only    Refresh Brave launcher scaling, page zoom, and profile settings.
                  Close Brave first so profile files can be updated.
  --firefox-only  Make Firefox the default browser and refresh user.js,
                  userChrome.css, and 140% default zoom.
  -h, --help      Show this help.
EOF
}

main() {
  if [[ "$#" -gt 0 ]]; then
    case "$1" in
      --brave-only)
        [[ "$#" -eq 1 ]] || { log_error "--brave-only does not accept additional arguments."; exit 1; }
        run_node "${LINUX_DIR}/setup-apps.mjs" brave
        return
        ;;
      --firefox-only)
        [[ "$#" -eq 1 ]] || { log_error "--firefox-only does not accept additional arguments."; usage >&2; exit 1; }
        log "Refreshing Firefox profile configuration..."
        run_node "${LINUX_DIR}/setup-apps.mjs" firefox
        log_success "Firefox profile configuration refreshed."
        return
        ;;
      -h|--help)
        usage
        return
        ;;
      *)
        log_error "Unknown argument: $1"
        usage >&2
        exit 1
        ;;
    esac
  fi

  log "Applying Linux system tweaks..."

  install_nerd_font "FiraCode Nerd Font" "FiraCode" "FiraCode.zip"
  install_nerd_font "Symbols Nerd Font" "SymbolsNerdFont" "NerdFontsSymbolsOnly.zip"
  install_morewaita_icon_theme
  disable_unused_daemons
  configure_zram
  configure_sysctl
  configure_journald
  configure_dnf
  configure_lid_switch
  configure_wakeup_sources
  configure_wifi_powersave
  configure_initramfs_bluetooth
  configure_firewall
  check_hyprland_session
  mask_desktop_user_units
  configure_user_units
  apply_gsettings_theme
  apply_gsettings_keyboard
  configure_blueman_headless
  run_node "${LINUX_DIR}/setup-apps.mjs" all
  add_user_to_video_group
  grant_i2c_access

  log_success "Linux tweaks applied."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
