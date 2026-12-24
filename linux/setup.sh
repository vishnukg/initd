#!/usr/bin/env bash
set -euo pipefail

# Linux system tweaks and config glue that don't fit the standard symlink flow:
#   - Fonts (FiraCode Nerd Font, Symbols Nerd Font)
#   - System fixes that need sudo (unused daemons off, ZRAM zstd, kernel VM/IO/
#     inotify/BBR sysctls, journald cap, DNF5 parallel downloads, `video` group
#     for the backlight keys, i2c access for DDC brightness, lid ignored on
#     external power, firewall closed above port 1024)
#   - Session/user-unit state: masking the hypridle/hyprpaper units this repo
#     autostarts from hyprland.lua instead, enabling hyprmoncfgd and the
#     night-light schedule timer
#   - gsettings that GTK/portal apps read (theme, fonts, cursor, keyboard),
#     kept in sync with hyprland.lua so GNOME and Hyprland feel the same
#   - Session scripts linked to absolute ~/.config/ paths (the shell uses them)
#   - Firefox profile glue (profile path is dynamic) and default browser
#
# Wayland/Hyprland only — the old X11 fixes (xorg TearFree, autorandr, picom,
# xsettingsd, Xresources) are gone; Hyprland handles compositing, monitors and
# per-monitor scale natively.
#
# Safe to re-run. Standard ~/.config symlinks are handled by shared/lib/link.sh.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
CONFIGS_DIR="${LINUX_DIR}/configs"
SCRIPTS_DIR="${LINUX_DIR}/scripts"

# setup.sh is also useful on its own, so give special-case links the same
# recoverable backup behaviour as shared/lib/link.sh.
export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/logging.sh"
# shellcheck disable=SC1091
source "${ROOT_DIR}/shared/lib/bootstrap.sh"

# Standalone runs (e.g. `linux/setup.sh --firefox-only`) from bash or SSH may
# not have ~/.local/bin on PATH yet; prepend it so mise is found.
prepend_local_bin

# ── Fonts ─────────────────────────────────────────────────────────────────────
install_firacode_nerd_font() (
  local font_dir="${HOME}/.local/share/fonts/FiraCode"

  if ls "${font_dir}"/*.ttf >/dev/null 2>&1; then
    log_success "FiraCode Nerd Font already installed."
    return
  fi

  require_command curl "to download Nerd Fonts"
  require_command unzip "to extract Nerd Fonts"

  mkdir -p "${font_dir}"
  local archive
  archive="$(mktemp "${TMPDIR:-/tmp}/initd-firacode.XXXXXX")"
  trap 'rm -f "${archive}"' EXIT
  log "Downloading FiraCode Nerd Font..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.zip" \
    -o "${archive}"
  unzip -q -o "${archive}" "*.ttf" -d "${font_dir}"
  fc-cache -f "${font_dir}" >/dev/null
  log_success "FiraCode Nerd Font installed."
)

install_symbols_nerd_font() (
  # Berkeley Mono (both terminals' font) carries no Nerd Font icon glyphs, so
  # kitty's symbol_map and Ghostty's font-codepoint-map both send the Private
  # Use Area to this family — remove it and icons silently change width.
  # Fedora packages no equivalent; macOS gets it from the
  # font-symbols-only-nerd-font cask in macos/Brewfile. Both builds are
  # installed: the non-Mono one is what the configs name (natural-width
  # icons), the Mono one is on hand for single-cell glyphs like powerline
  # separators.
  local font_dir="${HOME}/.local/share/fonts/SymbolsNerdFont"

  if ls "${font_dir}"/*.ttf >/dev/null 2>&1; then
    log_success "Symbols Nerd Font already installed."
    return
  fi

  require_command curl "to download Nerd Fonts"
  require_command unzip "to extract Nerd Fonts"

  mkdir -p "${font_dir}"
  local archive
  archive="$(mktemp "${TMPDIR:-/tmp}/initd-symbols.XXXXXX")"
  trap 'rm -f "${archive}"' EXIT
  log "Downloading Symbols Nerd Font..."
  curl -fL --progress-bar --max-time 300 \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/NerdFontsSymbolsOnly.zip" \
    -o "${archive}"
  unzip -q -o "${archive}" "*.ttf" -d "${font_dir}"
  fc-cache -f "${font_dir}" >/dev/null
  log_success "Symbols Nerd Font installed."
)

install_morewaita_icon_theme() (
  # MoreWaita extends Adwaita with crisp, uniform modern icons for third-party
  # apps (Brave, Kitty, 1Password, VS Code, etc.) while inheriting Adwaita for
  # everything else. Installed per-user so it needs no sudo or extra COPR.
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
  # Idle background daemons this machine gets nothing from. Each is checked
  # first so sudo is only invoked when something actually needs disabling.
  #   ModemManager               — no cellular modem on this hardware; optional
  #                                NetworkManager plugin, safe to drop.
  #   abrt*                      — Fedora's crash reporter (~57 MB resident).
  #   rsyslog                    — duplicates the journal into /var/log/messages
  #                                (~28 MB); journalctl is the log here.
  #   NetworkManager-wait-online — stalls boot waiting for Wi-Fi; nothing at
  #                                boot needs network-online.target here.
  #   stratisd                   — Stratis storage daemon (runs with debug logs
  #                                on Fedora 45); this machine uses Btrfs.
  #   switcheroo-control         — hybrid GPU switcher; single Intel iGPU here.
  #   mdmonitor / raid-check     — mdadm software RAID; single NVMe drive.
  #   atd                        — legacy one-shot scheduler; systemd timers
  #                                handle scheduling here.
  # Kept on purpose: crond (Brave installs /etc/cron.daily/brave-browser),
  # sssd (in case of Kerberos/auth), intel_lpmd, thermald, tuned.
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
    # Absent units can print nothing to stdout; do not pass them to disable,
    # whose failure would abort the rest of setup under set -e.
    [[ "$(systemctl show -p LoadState --value "${unit}" 2>/dev/null)" == loaded ]] || continue
    state="$(systemctl is-enabled "${unit}" 2>/dev/null || true)"
    if [[ "${state}" == static ]]; then
      # Static units have no [Install] section: `disable` is a no-op and leaves
      # them `static`, which would re-prompt sudo on every re-run. Mask them.
      to_mask+=("${unit}")
    elif [[ ! "${state}" =~ ^(disabled|masked)$ ]] || systemctl is-active --quiet "${unit}"; then
      to_disable+=("${unit}")
    fi
  done

  if [[ "${#to_disable[@]}" -eq 0 && "${#to_mask[@]}" -eq 0 ]]; then
    log_success "Unused daemons already disabled."
  else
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
  fi

  # packagekit — D-Bus system-activated (static unit, no [Install] section, so
  # `disable` alone doesn't stop it respawning). Backs gnome-software/Discover
  # and the codec/font auto-install prompts, neither used here since packages
  # are managed directly via dnf5/COPR; idles at 140-170 MB once activated.
  # `mask` (not `disable`) is required to actually block D-Bus activation.
  if [[ "$(systemctl is-enabled packagekit.service 2>/dev/null)" == masked ]]; then
    log_success "packagekit already masked."
  else
    log "Masking packagekit (unused, D-Bus-activated at ~150 MB)."
    sudo systemctl mask --now packagekit.service >/dev/null 2>&1
    log_success "Masked packagekit."
  fi
}

configure_zram() {
  # Override Fedora's 8 GiB lzo-rle zram default with full-RAM zstd (reasons in
  # the drop-in). Copied rather than linked, and only when it differs. Leaving
  # a live swap device untouched avoids disrupting an active session; the new
  # size and compressor apply on the next boot (or on manual swap restart).
  local source="${CONFIGS_DIR}/zram/zram-generator.conf"
  local target="${ZRAM_CONF_TARGET:-/etc/systemd/zram-generator.conf}"
  if cmp -s "${source}" "${target}"; then
    log_success "ZRAM already configured (zstd, full RAM)."
    return
  fi
  log "Installing ZRAM config: zstd compression across full RAM..."
  sudo install -D -m 0644 "${source}" "${target}"
  sudo systemctl daemon-reload
  log_success "ZRAM configured (zstd, full RAM); applies on next boot."
}

configure_sysctl() {
  # ZRAM VM tuning, DRAM-less NVMe writeback caps, raised inotify limits,
  # NMI watchdog off, and FQ + TCP BBR (reasons in the drop-ins). Load the
  # modules first so systemd-sysctl can switch qdisc and congestion control
  # immediately without waiting for a reboot.
  local sysctl_source="${CONFIGS_DIR}/sysctl/90-initd.conf"
  local modules_source="${CONFIGS_DIR}/modules-load/90-initd-bbr.conf"
  local sysctl_dir="${SYSCTL_DROPIN_DIR:-/etc/sysctl.d}"
  local modules_dir="${MODULES_LOAD_DIR:-/etc/modules-load.d}"
  local sysctl_target="${sysctl_dir}/90-initd.conf"
  local modules_target="${modules_dir}/90-initd-bbr.conf"
  if cmp -s "${sysctl_source}" "${sysctl_target}" && cmp -s "${modules_source}" "${modules_target}"; then
    log_success "Kernel sysctls already configured (ZRAM VM, NVMe writeback, inotify, BBR)."
    return
  fi
  log "Installing kernel sysctl and BBR module drop-ins..."
  sudo install -D -m 0644 "${modules_source}" "${modules_target}"
  sudo install -D -m 0644 "${sysctl_source}" "${sysctl_target}"
  sudo modprobe sch_fq >/dev/null 2>&1 || true
  sudo modprobe tcp_bbr >/dev/null 2>&1 || true
  sudo /usr/lib/systemd/systemd-sysctl "${sysctl_target}"
  log_success "Kernel sysctls applied (ZRAM VM, NVMe writeback, inotify, BBR)."
}

configure_journald() {
  # Cap persistent journal storage at 250 MiB / 2 weeks and vacuum existing
  # logs once on install. Copied rather than linked, and only when it differs.
  local source="${CONFIGS_DIR}/journald/90-initd.conf"
  local dropin_dir="${JOURNALD_DROPIN_DIR:-/etc/systemd/journald.conf.d}"
  local target="${dropin_dir}/90-initd.conf"
  if cmp -s "${source}" "${target}"; then
    log_success "journald already capped (250M, 2 weeks)."
    return
  fi
  log "Installing journald drop-in: cap logs at 250M / 2 weeks..."
  sudo install -D -m 0644 "${source}" "${target}"
  sudo systemctl restart systemd-journald.service
  sudo journalctl --vacuum-size=250M --vacuum-time=2weeks >/dev/null 2>&1 || true
  log_success "journald capped at 250M / 2 weeks and vacuumed."
}

configure_dnf() {
  # Raise DNF5 parallel downloads from 3 to 10 (copied drop-in under
  # /etc/dnf/libdnf5.conf.d/ so Fedora's /etc/dnf/dnf.conf stays untouched).
  local source="${CONFIGS_DIR}/dnf/90-initd.conf"
  local dropin_dir="${DNF_DROPIN_DIR:-/etc/dnf/libdnf5.conf.d}"
  local target="${dropin_dir}/90-initd.conf"
  if cmp -s "${source}" "${target}"; then
    log_success "DNF5 already configured (10 parallel downloads)."
    return
  fi
  log "Installing DNF5 drop-in: 10 parallel downloads..."
  sudo install -D -m 0644 "${source}" "${target}"
  log_success "DNF5 configured for 10 parallel downloads."
}

configure_lid_switch() {
  # Clamshell mode: ignore the lid on external power (the reason is in the
  # drop-in itself). Copied rather than linked so the root-read policy is not a
  # file any user process can rewrite, and only when it differs, so a re-run
  # needs no sudo. logind re-reads logind.conf.d on SIGHUP; restarting it
  # instead would tear down every session, this one included.
  local source="${CONFIGS_DIR}/logind/initd-lid-switch.conf"
  local dropin_dir="${LOGIND_DROPIN_DIR:-/etc/systemd/logind.conf.d}"
  local target="${dropin_dir}/initd-lid-switch.conf"
  if cmp -s "${source}" "${target}"; then
    log_success "Lid switch already ignored on external power (clamshell)."
    return
  fi
  log "Installing logind drop-in: ignore lid close on external power (clamshell)..."
  sudo install -D -m 0644 "${source}" "${target}"
  sudo systemctl kill -s HUP systemd-logind.service
  log_success "Lid close on external power no longer suspends."
}

configure_wakeup_sources() {
  # Wake a sleeping, closed laptop when the USB-C monitor is plugged in (the
  # reason, and why it was once removed, is in the rule itself). Copied like
  # the logind drop-in, and only when it differs. The trigger replays "add"
  # for just the root hubs, so the rule applies now rather than at next boot.
  local source="${CONFIGS_DIR}/udev/90-initd-wakeup.rules"
  local rules_dir="${UDEV_RULES_DIR:-/etc/udev/rules.d}"
  local target="${rules_dir}/90-initd-wakeup.rules"
  if cmp -s "${source}" "${target}"; then
    log_success "Plugging in a USB device already wakes the laptop from sleep."
    return
  fi
  log "Installing udev rule: plugging in a USB device wakes from sleep..."
  sudo install -D -m 0644 "${source}" "${target}"
  sudo udevadm control --reload
  sudo udevadm trigger --action=add --subsystem-match=usb --attr-match=bDeviceClass=09 --sysname-match='usb[0-9]*'
  log_success "Plugging in the monitor now wakes the laptop."
}

configure_wifi_powersave() {
  # Wi-Fi power save off on AC, on on battery (the reason is in the dispatcher
  # script). Two root-owned copies, each only when it differs: the dispatcher
  # script, which NetworkManager runs on every connection "up" (NM turns power
  # save back on at each activation), and a udev rule that re-runs it on plug
  # and unplug. The script runs once at the end so it applies now.
  local script_source="${CONFIGS_DIR}/networkmanager/90-initd-wifi-powersave"
  local rule_source="${CONFIGS_DIR}/udev/90-initd-wifi-powersave.rules"
  local dispatcher_dir="${NM_DISPATCHER_DIR:-/etc/NetworkManager/dispatcher.d}"
  local rules_dir="${UDEV_RULES_DIR:-/etc/udev/rules.d}"
  local script_target="${dispatcher_dir}/90-initd-wifi-powersave"
  local rule_target="${rules_dir}/90-initd-wifi-powersave.rules"
  if cmp -s "${script_source}" "${script_target}" && cmp -s "${rule_source}" "${rule_target}"; then
    log_success "Wi-Fi power save already follows AC (off plugged in, on on battery)."
    return
  fi
  log "Installing Wi-Fi power save switch: off on AC, on on battery..."
  sudo install -D -m 0755 "${script_source}" "${script_target}"
  sudo install -D -m 0644 "${rule_source}" "${rule_target}"
  sudo udevadm control --reload
  sudo "${script_target}" apply
  log_success "Wi-Fi power save now follows AC."
}

configure_initramfs_bluetooth() {
  # A Bluetooth keyboard at the LUKS passphrase prompt (the reason is in the
  # drop-in itself). Copied like the logind drop-in, and only when it differs.
  # --regenerate-all rebuilds every installed kernel's initramfs, so a kernel
  # installed but not yet booted gets it too; later kernels pick the drop-in up
  # from their own %posttrans. Pairing a new keyboard later needs a manual
  # `sudo dracut -f --regenerate-all`, since the pairing is copied in.
  # dracut's "If you need to use bluetooth, please include it explicitly"
  # warning keeps printing even with the module included: its check() warns
  # whenever a paired keyboard exists, before it knows the module was asked
  # for. Verify with `sudo lsinitrd -m /boot/initramfs-$(uname -r).img`.
  local source="${CONFIGS_DIR}/dracut/initd-bluetooth.conf"
  local dropin_dir="${DRACUT_DROPIN_DIR:-/etc/dracut.conf.d}"
  local target="${dropin_dir}/initd-bluetooth.conf"
  if cmp -s "${source}" "${target}"; then
    log_success "Initramfs already includes Bluetooth (keyboard at the LUKS prompt)."
    return
  fi
  log "Installing dracut drop-in: Bluetooth in the initramfs, then rebuilding it..."
  sudo install -D -m 0644 "${source}" "${target}"
  sudo dracut -f --regenerate-all
  log_success "Bluetooth keyboards work at the LUKS passphrase prompt."
}

configure_firewall() {
  # Fedora's FedoraWorkstation zone accepts every port from 1025 to 65535, TCP
  # and UDP, from whatever network the laptop joins, so anything listening on
  # 0.0.0.0 above 1024 (a dev server, passim on 27500, LLMNR on 5355) is
  # reachable from a cafe's Wi-Fi. Close that range and let back in only the
  # unsolicited traffic this machine needs. Replies to connections it opens
  # (browsing, ssh out, WebRTC) are accepted by conntrack either way.
  #   mdns       — Avahi's discovery: the AirPlay speakers PipeWire finds, printers.
  #   6001-6129  — AirPlay audio. PipeWire's RAOP sink (module-raop-sink.c, 1.6)
  #                binds UDP 6001 (control) and 6002 (timing) per stream, counting
  #                up past ports in use for MAX_PORT_RETRY (128) tries, and the
  #                speaker sends timing requests there, possibly before PipeWire's
  #                first packet would have opened the way, so conntrack alone
  #                cannot be relied on.
  # Each change is checked first (reading needs no sudo) and applied to both
  # the saved config and the running firewall, rather than through --reload,
  # which would also drop the runtime state Docker keeps in its own zone.
  # Checked against the exact entries --list-ports prints, never --query-port:
  # firewalld answers a query (and refuses an add, fw_policy.py add_port) for
  # any port an open range already covers, so with 1025-65535/udp still open
  # 6001-6129/udp reads as present. That is also why the removals come first.
  # One firewall-cmd call per change: its --permanent zone options are a single
  # if/elif chain, one kind of option per call, and a combined --add-service
  # plus --add-port call failed here and applied neither.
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

# ── Hyprland session ──────────────────────────────────────────────────────────
check_hyprland_session() {
  # Fedora's hyprland package ships the GDM session entry; verify it's there so
  # the login screen actually offers Hyprland next to GNOME.
  if [[ -f /usr/share/wayland-sessions/hyprland.desktop ]]; then
    log_success "Hyprland session available at the login screen."
  else
    log_warn "No /usr/share/wayland-sessions/hyprland.desktop — is the hyprland package installed?"
  fi
}

mask_desktop_user_units() {
  # hypridle/hyprpaper's upstream systemd user units may be enabled at
  # graphical-session.target, so they also launch inside GNOME sessions
  # (where hyprpaper segfaults) and race the hl.on("hyprland.start", ...)
  # autostart block in hyprland.lua under Hyprland. This repo owns autostart
  # via that block, so mask the units at the user level.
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

enable_hyprmoncfg() {
  if ! command -v hyprmoncfgd >/dev/null 2>&1; then
    log_warn "hyprmoncfgd not found; skipping monitor profile service."
    return
  fi
  # Start it from graphical-session.target, not the packaged default.target:
  # that target is reached (via initd-hyprland-session.service) only once
  # Hyprland is up and the session env is imported, so the daemon's first
  # apply succeeds instead of failing and waiting for a poll. The managed
  # drop-in adds ConditionEnvironment=XDG_CURRENT_DESKTOP=Hyprland so GNOME
  # sessions, which also reach that target, never start it.
  local wants="${HOME}/.config/systemd/user/graphical-session.target.wants/hyprmoncfgd.service"
  local default_want="${HOME}/.config/systemd/user/default.target.wants/hyprmoncfgd.service"
  systemctl --user daemon-reload
  if [[ -L "${wants}" && ! -e "${default_want}" ]]; then
    log_success "hyprmoncfgd already wired to graphical-session.target."
  else
    [[ -e "${default_want}" ]] && systemctl --user disable hyprmoncfgd.service >/dev/null 2>&1
    systemctl --user add-wants graphical-session.target hyprmoncfgd.service >/dev/null 2>&1
    log_success "hyprmoncfgd wired to graphical-session.target (Hyprland-only)."
  fi
  systemctl --user start hyprmoncfgd.service >/dev/null 2>&1 || true
}

configure_wallpaper() {
  # The wallpaper link hyprpaper.conf points at, and the theme files the bar,
  # rofi and hyprlock read (defaults until a wallpaper is picked). Idempotent;
  # Hyprland runs the same `ensure` at every login before hyprpaper starts.
  run_node "${SCRIPTS_DIR}/wallpaper.mjs" ensure
  systemctl --user daemon-reload
  systemctl --user enable --now initd-wallpaper-rotate.timer >/dev/null 2>&1
  log_success "Wallpaper link and theme files in place; hourly rotation timer enabled."
}

enable_quickshell() {
  # The bar runs as a user unit so a crash restarts it (Restart=on-failure)
  # instead of leaving the session without a bar until the next login. It is
  # WantedBy=graphical-session.target and Hyprland-only; hyprland.lua also
  # restarts it at every login so it picks up the fresh session environment.
  # Not started here: from SSH or a TTY there is no Wayland session for it.
  systemctl --user daemon-reload
  systemctl --user enable initd-quickshell.service >/dev/null 2>&1
  log_success "Quickshell unit enabled (restarts on failure)."
}

enable_night_light_schedule() {
  # Units are managed links (linux/managed-links.sh). The timer fires `auto`
  # at 07:00 and 19:00; the oneshot is also wanted by graphical-session.target
  # so a login inside the warm window comes up warm. Start the oneshot now so
  # the current schedule applies without waiting for a boundary.
  systemctl --user daemon-reload
  systemctl --user enable --now night-light-schedule.timer >/dev/null 2>&1
  systemctl --user enable night-light-schedule.service >/dev/null 2>&1
  systemctl --user start night-light-schedule.service >/dev/null 2>&1 || true
  log_success "Night-light schedule enabled (warm 19:00-07:00)."
}

configure_links() {
  run_node "${SCRIPTS_DIR}/config-links.mjs"
}

configure_firefox() {
  run_node "${SCRIPTS_DIR}/firefox-profile.mjs" setup
}

configure_brave() {
  run_node "${SCRIPTS_DIR}/brave-profile.mjs"
}

# Shadows Fedora's Ghostty desktop entry so rofi/.desktop launches get one
# process per window instead of joining a single-instance server (the leak).
configure_ghostty_launcher() {
  run_node "${SCRIPTS_DIR}/ghostty-launcher.mjs"
}

apply_gsettings_theme() {
  # GTK3 apps read gtk-3.0/settings.ini, but GTK4/libadwaita apps on Wayland
  # get their theme through xdg-desktop-portal, which reads gsettings/dconf.
  # Keep both in sync or modern apps silently fall back to Fedora's Adwaita.
  if ! command -v gsettings >/dev/null 2>&1; then
    log_warn "gsettings not available — skipping theme sync."
    return
  fi
  local icon_theme="Adwaita" cursor_theme="Adwaita"
  if [[ -f "${HOME}/.local/share/icons/MoreWaita/index.theme" || -f /usr/share/icons/MoreWaita/index.theme ]]; then
    icon_theme="MoreWaita"
  fi
  # Breeze (breeze-cursor-theme, packages.txt) when installed, else Adwaita,
  # which is always present -- the same choice hyprland.lua makes for
  # XCURSOR_THEME, so GTK apps and Hyprland draw the same cursor.
  if [[ -f /usr/share/icons/breeze_cursors/index.theme ]]; then
    cursor_theme="breeze_cursors"
  fi
  # 24 is the standard crisp logical cursor size on a 1920x1200 workspace.
  # hyprland.lua's hl.env("XCURSOR_SIZE", ...) controls the Hyprland cursor
  # (this gsetting only affects GTK apps) — keep the two in sync.
  # rsms-inter-fonts is installed by linux/bootstrap.sh. Grayscale AA with no
  # hinting is closest to macOS CoreText on a 224 PPI panel and stays stable
  # across Wayland fractional scales.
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
  log_success "gsettings theme and fonts synced (MoreWaita/Adwaita, grayscale AA, unhinted)."
}

apply_gsettings_keyboard() {
  # Mirror hyprland.lua input settings in GNOME so both sessions feel the
  # same: caps lock as ctrl (kb_options = ctrl:nocaps) and key repeat
  # (repeat_delay = 225, repeat_rate = 35/s → interval 1000/35 ≈ 28ms).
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
  # Bluetooth lives in Quickshell's quick settings (the Bluetooth page), so
  # blueman's tray icon would be a duplicate. blueman-applet keeps running as
  # BlueZ's pairing agent (PIN/passkey prompts) and OBEX receiver, which
  # Quickshell does not provide; what goes is the tray (~50 MB, its own
  # process). Three plugins have to be off for that, not one: StatusIcon is
  # what launches blueman-tray, but blueman loads a disabled plugin anyway
  # when another plugin depends on it (PluginManager.__load_plugin loads
  # __depends__ unconditionally), and ShowConnected depends on StatusIcon;
  # StatusNotifierItem is the tray's registration. With only '!StatusIcon'
  # the tray came back at every login (found 2026-11-05). Each missing entry
  # is appended to the existing plugin-list; a no-op once all are present.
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
  # GVariant string array: "@as []" when empty, "['A', 'B']" otherwise.
  if [[ "${plugins}" == *"[]" ]]; then
    plugins="[${joined}]"
  else
    plugins="${plugins%]}, ${joined}]"
  fi
  if ! gsettings set org.blueman.general plugin-list "${plugins}" 2>/dev/null; then
    log_warn "gsettings could not update blueman settings (no D-Bus session?) — skipping; re-run linux/setup.sh inside a desktop session."
    return
  fi
  # blueman-applet unloads the plugins live, but the tray process it already
  # launched outlives that -- and the unload itself fires blueman's
  # plugins-changed handler, which relaunches blueman-tray one last time
  # before StatusIcon is gone. Reap it once it has settled.
  if pgrep -x blueman-applet >/dev/null 2>&1; then
    sleep 1
    pkill -x blueman-tray 2>/dev/null || true
  fi
  log_success "blueman tray disabled; blueman-applet stays as the pairing agent."
}

add_user_to_video_group() {
  # /sys/class/backlight/*/brightness is root:video — membership is required
  # for the brightnessctl keybinds (XF86MonBrightness*) to work.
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
  # The brightness keys reach an external monitor over DDC/CI through the
  # GPU's i2c devices. ddcutil's udev rule (60-ddcutil-i2c.rules, uaccess)
  # hands them to the seat user, but udev applies it on a device add, so a
  # fresh install leaves /dev/i2c-* root-only until the next boot. Re-trigger
  # the add once; from then on every boot does it. Nothing to do when a device
  # is already writable, when there is none yet, or when ddcutil is absent.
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
  --brave-only  Refresh Brave interface scaling, page zoom and font sizes.
                  Close Brave first to allow profile settings to be updated.
  --firefox-only  Make Firefox the default browser and refresh its text
                  size, density and window buttons (user.js, userChrome.css)
                  and default zoom, without the rest of setup.sh —
                  useful right after installing Firefox for the first time,
                  or once content-prefs.sqlite exists so the zoom setting
                  (which needs it, and doesn't exist on a brand-new profile)
                  can be applied on a second pass.
  -h, --help      Show this help.
EOF
}

main() {
  if [[ "$#" -gt 0 ]]; then
    case "$1" in
      --brave-only)
        if [[ "$#" -ne 1 ]]; then
          log_error "--brave-only does not accept additional arguments."
          exit 1
        fi
        configure_brave
        return
        ;;
      --firefox-only)
        if [[ "$#" -ne 1 ]]; then
          log_error "--firefox-only does not accept additional arguments."
          usage >&2
          exit 1
        fi
        log "Refreshing Firefox profile configuration..."
        configure_firefox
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

  install_firacode_nerd_font
  install_symbols_nerd_font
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
  # The schedule's ExecStart must exist before its service/timer is started.
  configure_links
  enable_hyprmoncfg
  enable_night_light_schedule
  enable_quickshell
  configure_wallpaper

  apply_gsettings_theme
  apply_gsettings_keyboard
  configure_blueman_headless
  configure_firefox
  configure_brave
  configure_ghostty_launcher
  add_user_to_video_group
  grant_i2c_access

  log_success "Linux tweaks applied."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
