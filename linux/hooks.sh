#!/usr/bin/env bash
set -euo pipefail

# Linux-specific hooks invoked by mise bootstrap ([bootstrap.hooks] in
# shared/configs/mise/.config/mise/config.linux.toml), plus standalone helpers
# (`firmware`, `firefox`, `brave`). Everything declarative (COPRs, repos, dnf
# packages, /etc drop-ins + reloads, Docker socket activation, Fish login shell,
# static dotfiles) lives in config.linux.toml. Sourceable for tests.

ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LINUX_DIR="${LINUX_DIR:-${ROOT_DIR}/linux}"
SHARED_DIR="${SHARED_DIR:-${ROOT_DIR}/shared}"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

# ── Pre-packages hooks (conflicts, RPM Fusion, Intel video codecs) ────────────

missing_rpms() {
  [[ "$#" -gt 0 ]] || return 0
  LC_ALL=C rpm -q "$@" 2>/dev/null | sed -n 's/^package \(.*\) is not installed$/\1/p' || true
}

check_docker_conflicts() {
  local conflicts=() package
  for package in moby-engine podman-docker containerd runc; do
    rpm -q "${package}" >/dev/null 2>&1 && conflicts+=("${package}")
  done
  if [[ "${#conflicts[@]}" -gt 0 ]]; then
    log_error "Docker's official packages conflict with: ${conflicts[*]}"
    log_info "Remove those packages first, then re-run bootstrap.sh. Existing container data is left untouched."
    return 1
  fi
}

has_intel_gpu() {
  grep -qx 0x8086 /sys/class/drm/card*/device/vendor 2>/dev/null
}

# Fedora's Intel driver omits H.264/HEVC. RPM Fusion supplies the full driver
# and FFmpeg codecs (ffmpeg-free/libavcodec-freeworld/libva-utils are installed
# by [bootstrap.packages] right after this hook).
ensure_video_codecs() {
  local release channel releases=() changed=0
  release="$(rpm -E %fedora)"
  for channel in $(missing_rpms rpmfusion-free-release rpmfusion-nonfree-release); do
    channel="${channel#rpmfusion-}"
    channel="${channel%-release}"
    releases+=("https://mirrors.rpmfusion.org/${channel}/fedora/rpmfusion-${channel}-release-${release}.noarch.rpm")
  done
  if [[ "${#releases[@]}" -gt 0 ]]; then
    sudo dnf install -y "${releases[@]}"
    changed=1
  fi
  if [[ "$(dnf repo list --enabled 2>/dev/null | grep -cE '^rpmfusion-(free|nonfree)(-updates)? ')" != 4 ]]; then
    sudo dnf config-manager setopt rpmfusion-free.enabled=1 rpmfusion-free-updates.enabled=1 \
      rpmfusion-nonfree.enabled=1 rpmfusion-nonfree-updates.enabled=1
  fi

  if ! has_intel_gpu; then
    log_info "No Intel GPU detected — skipping intel-media-driver."
  elif rpm -q libva-intel-media-driver >/dev/null 2>&1; then
    sudo dnf swap -y libva-intel-media-driver intel-media-driver
    changed=1
  elif ! rpm -q intel-media-driver >/dev/null 2>&1; then
    sudo dnf install -y --setopt=install_weak_deps=False intel-media-driver
    changed=1
  fi

  if [[ "${changed}" == 1 ]]; then
    log_success "Video codec repos/drivers configured. Restart Firefox after package changes."
  else
    log_success "Video codec repos/drivers already configured."
  fi
}

# ── Post-packages hooks (hyprmoncfg RPM, groups, i2c) ─────────────────────────

# Install or upgrade hyprmoncfg from its upstream GitHub release rpm (the old
# paolino/hyprmoncfg COPR stalled at 1.17.0, before wake-recovery fixes).
# Every install step stops explicitly: ensure_hyprmoncfg calls this before `||`,
# where bash ignores set -e, so a failed checksum would otherwise reach dnf.
install_hyprmoncfg() (
  local release_base="${HYPRMONCFG_RELEASE_BASE:-https://github.com/crmne/hyprmoncfg/releases/latest/download}"
  local arch="${HYPRMONCFG_ARCH:-$(uname -m)}"
  local work=""
  trap '[[ -z "${work}" ]] || rm -rf "${work}"' EXIT

  require_command curl "to download hyprmoncfg releases"
  work="$(mktemp -d)" || return 1

  log "Checking the latest hyprmoncfg release..."
  if ! curl -fsSL --max-time 120 -o "${work}/checksums" "${release_base}/packaging-checksums.txt"; then
    log_warn "Could not reach the hyprmoncfg release page; keeping the installed version."
    return 0
  fi

  local rpm_name
  rpm_name="$(grep -oE "hyprmoncfg-[0-9][^[:space:]]*\.${arch}\.rpm" "${work}/checksums" | head -n1 || true)"
  if [[ -z "${rpm_name}" ]]; then
    log_warn "The latest hyprmoncfg release has no ${arch} rpm; keeping the installed version."
    return 0
  fi

  local latest installed
  latest="${rpm_name#hyprmoncfg-}"
  latest="${latest%%-*}"
  installed="$(rpm -q --qf '%{VERSION}' hyprmoncfg 2>/dev/null)" || installed=""
  if [[ "${installed}" == "${latest}" ]]; then
    log_success "hyprmoncfg ${latest} already installed."
    return 0
  fi

  log "Installing hyprmoncfg ${latest} (installed: ${installed:-none})..."
  curl -fsSL --max-time 120 -o "${work}/${rpm_name}" "${release_base}/${rpm_name}" \
    || { log_error "Could not download ${rpm_name}."; return 1; }
  (cd "${work}" && awk -v f="${rpm_name}" '$2 == f { print; found = 1 } END { exit !found }' checksums | sha256sum -c --quiet -) \
    || { log_error "${rpm_name} does not match its published checksum; not installing it."; return 1; }
  sudo dnf install -y "${work}/${rpm_name}" || return 1
  if systemctl --user is-active --quiet hyprmoncfgd.service 2>/dev/null; then
    systemctl --user daemon-reload || return 1
    systemctl --user restart hyprmoncfgd.service || return 1
  fi
  log_success "hyprmoncfg ${latest} installed."
)

ensure_hyprmoncfg() {
  install_hyprmoncfg \
    || log_warn "hyprmoncfg install failed; re-run linux/bootstrap.sh."
}

ensure_group_membership() {
  local group="$1" reason="$2"
  local account_name="${USER:-$(id -un)}"
  if grep -qw "${group}" <<<"$(id -nG "${account_name}")"; then
    log_success "${account_name} already belongs to the ${group} group (${reason})."
    return
  fi
  log "Adding ${account_name} to the ${group} group (${reason})..."
  sudo usermod -aG "${group}" "${account_name}"
  log_warn "Added ${account_name} to the ${group} group. Log out and back in for it to take effect."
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

# ── Post-dotfiles hooks (fonts, wallpapers, daemons, firewall, units, gsettings)

ensure_local_fonts() {
  local src="${SHARED_DIR}/fonts/berkeley-mono"
  local dst="${HOME}/.local/share/fonts/berkeley-mono"
  if [[ ! -d "${src}" ]]; then
    log "No machine-local fonts to link (${src} absent) — skipping."
    return 0
  fi
  if [[ -L "${dst}" && "$(readlink "${dst}")" == "${src}" ]]; then
    log_success "Berkeley Mono fonts already linked."
    return 0
  fi
  mkdir -p "$(dirname "${dst}")"
  rm -rf "${dst}"
  ln -s "${src}" "${dst}"
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f "${dst}" >/dev/null || true
  log_success "Linked Berkeley Mono fonts (${dst})."
}

# Syncs wallpapers from github.com/vishnukg/wallpapers into ~/.local/share/wallpapers.
# Optional: warns and returns 0 when offline. Tries SSH first, falling back to HTTPS.
sync_wallpapers() {
  local wallpapers_dir="${HOME}/.local/share/wallpapers"
  local ssh_url="git@github.com:vishnukg/wallpapers.git"
  local https_url="https://github.com/vishnukg/wallpapers.git"

  if [[ -d "${wallpapers_dir}/.git" ]]; then
    log "Updating wallpapers..."
    if GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10" \
      git -C "${wallpapers_dir}" pull --ff-only --quiet; then
      log_success "Wallpapers up to date."
    else
      log_warn "Could not update ${wallpapers_dir} (offline?) — keeping existing wallpapers."
    fi
    return 0
  fi

  if [[ -e "${wallpapers_dir}" || -L "${wallpapers_dir}" ]]; then
    log_warn "${wallpapers_dir} exists but is not a git clone — skipping sync."
    return 0
  fi

  mkdir -p "$(dirname "${wallpapers_dir}")"
  log "Cloning wallpapers (${ssh_url})..."
  if GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10" \
    git clone --depth 1 --quiet "${ssh_url}" "${wallpapers_dir}"; then
    log_success "Wallpapers cloned into ${wallpapers_dir}."
    return 0
  fi

  log_warn "SSH clone failed — falling back to HTTPS (${https_url})."
  if GIT_TERMINAL_PROMPT=0 git clone --depth 1 --quiet "${https_url}" "${wallpapers_dir}"; then
    log_success "Wallpapers cloned into ${wallpapers_dir}."
  else
    log_warn "Could not clone ${https_url} — continuing without wallpapers."
  fi
}

# Both installers run before `||`, where set -e does nothing: every step needs
# its own exit. They unpack to a temporary directory first, so a truncated
# archive never leaves files that the next run takes for a finished install.
install_nerd_font() (
  local label="$1" folder="$2" zip="$3"
  local font_dir="${HOME}/.local/share/fonts/${folder}"

  if ls "${font_dir}"/*.ttf >/dev/null 2>&1; then
    log_success "${label} already installed."
    return
  fi

  require_command curl "to download Nerd Fonts"
  require_command unzip "to extract Nerd Fonts"

  local staging
  staging="$(mktemp -d "${TMPDIR:-/tmp}/initd-font.XXXXXX")" || exit 1
  trap 'rm -rf "${staging}"' EXIT
  log "Downloading ${label}..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/${zip}" \
    -o "${staging}/font.zip" || exit 1
  unzip -q -o "${staging}/font.zip" "*.ttf" -d "${staging}/ttf" || exit 1
  mkdir -p "${font_dir}" || exit 1
  mv "${staging}"/ttf/*.ttf "${font_dir}/" || exit 1
  fc-cache -f "${font_dir}" >/dev/null || exit 1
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
  staging="$(mktemp -d "${TMPDIR:-/tmp}/initd-morewaita.XXXXXX")" || exit 1
  trap 'rm -rf "${staging}"' EXIT
  log "Downloading MoreWaita icon theme..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/somepaulo/MoreWaita/archive/refs/heads/main.tar.gz" \
    -o "${staging}/morewaita.tar.gz" || exit 1
  tar -xzf "${staging}/morewaita.tar.gz" -C "${staging}" || exit 1
  mkdir -p "${HOME}/.local/share/icons" || exit 1
  rm -rf "${icon_dir}" || exit 1
  mv "${staging}/MoreWaita-main" "${icon_dir}" || exit 1
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "${icon_dir}" >/dev/null 2>&1 || true
  fi
  log_success "MoreWaita icon theme installed."
)

# Idle background daemons unused on this hardware. Kept as a hook rather than
# [bootstrap.services] because mise fails closed on optional units not installed
# on a given Fedora release. Checked first so configured re-runs need no sudo.
disable_unused_daemons() {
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

# Close FedoraWorkstation's wide 1025-65535 opening and keep only mDNS and
# AirPlay RAOP (UDP 6001-6129). Applied to permanent + runtime separately to
# avoid --reload dropping Docker's runtime zone state; one option per call.
configure_firewall() {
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

check_hyprland_session() {
  if [[ -f /usr/share/wayland-sessions/hyprland.desktop ]]; then
    log_success "Hyprland session available at the login screen."
  else
    log_warn "No /usr/share/wayland-sessions/hyprland.desktop — is the hyprland package installed?"
  fi
}

mask_desktop_user_units() {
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

  systemctl --user enable --now night-light-schedule.timer >/dev/null 2>&1
  systemctl --user enable night-light-schedule.service >/dev/null 2>&1
  systemctl --user start night-light-schedule.service >/dev/null 2>&1 || true
  log_success "Night-light schedule enabled (warm 19:00-07:00)."

  systemctl --user enable initd-quickshell.service >/dev/null 2>&1
  log_success "Quickshell unit enabled (restarts on failure)."

  systemctl --user enable --now initd-wallpaper-rotate.timer >/dev/null 2>&1
  log_success "Hourly wallpaper rotation timer enabled."
}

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
    log_warn "gsettings could not write theme settings (no D-Bus session?) — skipping; re-run linux/hooks.sh post-dotfiles inside a desktop session."
    return
  fi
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
    log_warn "gsettings could not write keyboard settings (no D-Bus session?) — skipping; re-run linux/hooks.sh post-dotfiles inside a desktop session."
    return
  fi
  log_success "gsettings keyboard synced (ctrl:nocaps, delay 225, interval 28ms)."
}

configure_blueman_headless() {
  if ! command -v gsettings >/dev/null 2>&1 \
      || ! grep -qx org.blueman.general <<<"$(gsettings list-schemas 2>/dev/null)"; then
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
    log_warn "gsettings could not update blueman settings (no D-Bus session?) — skipping; re-run linux/hooks.sh post-dotfiles inside a desktop session."
    return
  fi
  if pgrep -x blueman-applet >/dev/null 2>&1; then
    sleep 1
    pkill -x blueman-tray 2>/dev/null || true
  fi
  log_success "blueman tray disabled; blueman-applet stays as the pairing agent."
}

# ── Firmware update helper ────────────────────────────────────────────────────
update_firmware() {
  if ! command -v fwupdmgr >/dev/null 2>&1; then
    log_warn "fwupdmgr not found; skipping firmware updates."
    return
  fi
  log "Checking firmware updates..."
  local status=0
  sudo fwupdmgr refresh >/dev/null 2>&1 || status=$?
  [[ "${status}" == 0 || "${status}" == 2 ]] || log_warn "Firmware metadata refresh failed (exit ${status}); using cached metadata."
  # `update` exits 0 even with nothing to install; only `get-updates` says so (2).
  status=0
  sudo fwupdmgr get-updates --no-metadata-check --no-unreported-check >/dev/null 2>&1 || status=$?
  case "${status}" in
    0) ;;
    2) log_success "Firmware already up to date."; return ;;
    *) log_warn "Firmware check failed (exit ${status}); see fwupdmgr get-updates."; return ;;
  esac
  status=0
  sudo fwupdmgr update --assume-yes --no-reboot-check --no-unreported-check || status=$?
  case "${status}" in
    0) log_success "Firmware updated. A pending UEFI update applies on the next reboot." ;;
    2) log_success "Firmware already up to date." ;;
    *) log_warn "Firmware update failed (exit ${status}); see fwupdmgr get-updates." ;;
  esac
}

# ── Phase runners ─────────────────────────────────────────────────────────────
run_pre_packages() {
  check_docker_conflicts
  ensure_video_codecs
}

run_post_packages() {
  ensure_hyprmoncfg
  ensure_group_membership docker "Docker without sudo"
  ensure_group_membership video "backlight control"
  grant_i2c_access
}

run_post_dotfiles() {
  ensure_local_fonts
  sync_wallpapers
  install_nerd_font "FiraCode Nerd Font" "FiraCode" "FiraCode.zip" \
    || log_warn "FiraCode Nerd Font install failed; re-run linux/bootstrap.sh."
  install_nerd_font "Symbols Nerd Font" "SymbolsNerdFont" "NerdFontsSymbolsOnly.zip" \
    || log_warn "Symbols Nerd Font install failed; re-run linux/bootstrap.sh."
  install_morewaita_icon_theme \
    || log_warn "MoreWaita icon theme install failed; re-run linux/bootstrap.sh."
  disable_unused_daemons
  configure_firewall
  check_hyprland_session
  mask_desktop_user_units
  configure_user_units
  apply_gsettings_theme
  apply_gsettings_keyboard
  configure_blueman_headless
}

run_post_tools() {
  run_node "${LINUX_DIR}/scripts/wallpaper.mjs" ensure
  run_node "${LINUX_DIR}/setup-apps.mjs" all
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  prepend_local_bin
  case "${1:-}" in
    pre-packages)  run_pre_packages ;;
    post-packages) run_post_packages ;;
    post-dotfiles) run_post_dotfiles ;;
    post-tools)    run_post_tools ;;
    firmware)      update_firmware ;;
    firefox)       run_node "${LINUX_DIR}/setup-apps.mjs" firefox ;;
    brave)         run_node "${LINUX_DIR}/setup-apps.mjs" brave ;;
    *)
      printf 'Usage: %s <pre-packages|post-packages|post-dotfiles|post-tools|firmware|firefox|brave>\n' "${0##*/}" >&2
      exit 1
      ;;
  esac
fi
