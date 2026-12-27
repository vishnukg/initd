#!/usr/bin/env bash
set -euo pipefail

# Linux platform bootstrap & updater. Invoked by bootstrap.sh / update.sh for
# `linux`, or directly (`linux/bootstrap.sh [--update]`).
# Targets Fedora Workstation 44+ (dnf5). Hyprland and Ghostty come from COPRs.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
SHARED_DIR="${ROOT_DIR}/shared"

PACKAGES_FILE="${LINUX_DIR}/packages.txt"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

usage() {
  cat <<EOF
Usage: ${0##*/} [--update]

Bootstrap or update Fedora Workstation (dnf, firmware, mise, links, hooks).

Options:
  --update    Update dnf packages, firmware, hyprmoncfg, mise, links, hooks, and launchers only.
  -h, --help  Show this help.
EOF
}

ensure_fedora() {
  if [[ ! -f /etc/fedora-release ]]; then
    log_error "linux/bootstrap.sh only supports Fedora."
    exit 1
  fi
  require_command dnf "to install Fedora packages"
}

# ── Package queue ─────────────────────────────────────────────────────────────
# Every package step only *queues* what is missing (and adds its repo);
# install_queued_packages then resolves the lot in ONE dnf transaction.
DNF_QUEUE=()

missing_rpms() {
  [[ "$#" -gt 0 ]] || return 0
  LC_ALL=C rpm -q "$@" 2>/dev/null | sed -n 's/^package \(.*\) is not installed$/\1/p' || true
}

queue_packages() {
  local pkg
  while IFS= read -r pkg; do
    [[ -n "${pkg}" ]] && DNF_QUEUE+=("${pkg}")
  done < <(missing_rpms "$@")
}

install_queued_packages() {
  if [[ "${#DNF_QUEUE[@]}" -eq 0 ]]; then
    log_success "No dnf packages to install."
    return
  fi
  log "Installing ${#DNF_QUEUE[@]} dnf package(s): ${DNF_QUEUE[*]}"
  # --setopt=install_weak_deps=False keeps the installed set exact (no Recommends).
  sudo dnf install -y --setopt=install_weak_deps=False "${DNF_QUEUE[@]}"
  DNF_QUEUE=()
  log_success "dnf packages installed."
}

queue_docker() {
  local docker_repo=/etc/yum.repos.d/docker-ce.repo

  local conflicts=() package
  for package in moby-engine podman-docker containerd runc; do
    rpm -q "${package}" >/dev/null 2>&1 && conflicts+=("${package}")
  done
  if [[ "${#conflicts[@]}" -gt 0 ]]; then
    log_error "Docker's official packages conflict with: ${conflicts[*]}"
    log_info "Remove those packages first, then re-run bootstrap.sh. Existing container data is left untouched."
    return 1
  fi

  local before="${#DNF_QUEUE[@]}"
  queue_packages docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  if [[ "${#DNF_QUEUE[@]}" -eq "${before}" ]]; then
    log_success "Docker Engine already installed."
    return
  fi
  if [[ ! -f "${docker_repo}" ]]; then
    sudo dnf config-manager addrepo --from-repofile=https://download.docker.com/linux/fedora/docker-ce.repo
  fi
  log "Queued Docker Engine from Docker's official dnf repo."
}

# Runs after install_queued_packages: socket activation and group membership.
ensure_docker() {
  local account_name="${USER:-$(id -un)}"

  # docker.socket (not docker.service) keeps dockerd socket-activated instead of
  # idling at ~130 MB. Checked first so configured re-runs need no sudo.
  if [[ "$(systemctl is-enabled docker.socket 2>/dev/null || true)" == enabled \
    && "$(systemctl is-enabled docker.service 2>/dev/null || true)" != enabled ]] \
    && systemctl is-active --quiet docker.socket; then
    log_success "docker.socket already enabled (docker.service socket-activated)."
  else
    sudo systemctl disable docker.service >/dev/null 2>&1 || true
    sudo systemctl enable --now docker.socket
  fi
  if id -nG "${account_name}" | grep -qw docker; then
    log_success "${account_name} already belongs to the docker group."
  else
    sudo usermod -aG docker "${account_name}"
    log_warn "Added ${account_name} to the docker group. Log out and back in before using Docker without sudo."
  fi
}

ensure_coprs() {
  local enabled copr
  enabled="$(LC_ALL=C dnf copr list 2>/dev/null | grep -v '(disabled)' || true)"
  for copr in "$@"; do
    if grep -qE "/${copr}$" <<< "${enabled}"; then
      continue
    fi
    log "Enabling COPR ${copr}..."
    sudo dnf copr enable -y "${copr}"
  done
}

has_intel_gpu() {
  grep -qx 0x8086 /sys/class/drm/card*/device/vendor 2>/dev/null
}

ensure_video_codecs() {
  # Fedora's Intel driver omits H.264/HEVC. RPM Fusion supplies the full driver
  # and FFmpeg codecs; checked first so configured re-runs need no sudo/dnf.
  local release channel releases=() changed=0 before="${#DNF_QUEUE[@]}"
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
  else
    queue_packages intel-media-driver
  fi
  queue_packages ffmpeg-free libavcodec-freeworld libva-utils

  if [[ "${#DNF_QUEUE[@]}" -ne "${before}" ]]; then
    log "Queued video codecs. Restart Firefox after bootstrap installs them."
  elif [[ "${changed}" == 1 ]]; then
    log_success "Video codecs installed. Restart Firefox after package changes."
  else
    log_success "Video codecs already installed."
  fi
}

queue_listed_packages() {
  ensure_coprs "sdegler/hyprland" "scottames/ghostty"

  local packages=() pkg list before="${#DNF_QUEUE[@]}"
  # Captured first: a failure inside `< <(...)` would not stop bootstrap.
  list="$(read_package_list "${PACKAGES_FILE}")"
  while IFS= read -r pkg; do
    packages+=("${pkg}")
  done <<< "${list}"

  queue_packages "${packages[@]}"
  if [[ "${#DNF_QUEUE[@]}" -eq "${before}" ]]; then
    log_success "All ${#packages[@]} packages.txt packages already installed."
  fi

  # c-development is Fedora's build-essential equivalent; checked locally via rpm.
  if rpm -q gcc gcc-c++ make >/dev/null 2>&1; then
    log_success "C Development Tools group already installed."
  else
    DNF_QUEUE+=("@c-development")
  fi
}

ensure_gh() {
  if command -v gh >/dev/null 2>&1; then
    log_success "gh CLI already installed."
    return
  fi
  if [[ ! -f /etc/yum.repos.d/gh-cli.repo ]]; then
    sudo dnf config-manager addrepo --from-repofile=https://cli.github.com/packages/rpm/gh-cli.repo
  fi
  DNF_QUEUE+=(gh)
  log "Queued gh CLI from its official dnf repo."
}

queue_rpm_repo() {
  local cmd="$1" pkg="$2" label="$3" repo_file="$4" repo_id="$5" repo_name="$6" gpgkey="$7" baseurl="$8" repo_gpgcheck="${9:-0}"
  if command -v "${cmd}" >/dev/null 2>&1; then
    log_success "${label} already installed."
    return
  fi
  sudo rpm --import "${gpgkey}"
  {
    printf '[%s]\nname=%s\nbaseurl=%s\nenabled=1\ngpgcheck=1\n' "${repo_id}" "${repo_name}" "${baseurl}"
    [[ "${repo_gpgcheck}" == 1 ]] && printf 'repo_gpgcheck=1\n'
    printf 'gpgkey=%s\n' "${gpgkey}"
  } | sudo tee "${repo_file}" >/dev/null
  DNF_QUEUE+=("${pkg}")
  log "Queued ${label} from its official dnf repo."
}

ensure_1password() {
  queue_rpm_repo 1password 1password "1Password" \
    /etc/yum.repos.d/1password.repo 1password "1Password Stable Channel" \
    https://downloads.1password.com/linux/keys/1password.asc \
    'https://downloads.1password.com/linux/rpm/stable/$basearch' 1
}

ensure_brave() {
  queue_rpm_repo brave-browser brave-browser "Brave" \
    /etc/yum.repos.d/brave-browser.repo brave-browser "Brave Browser" \
    https://brave-browser-rpm-release.s3.brave.com/brave-core.asc \
    'https://brave-browser-rpm-release.s3.brave.com/$basearch' 0
}

get_login_shell() {
  getent passwd "$1" | cut -d: -f7
}

set_login_shell() {
  # usermod (shadow-utils) is always present on Fedora; chsh is optional.
  sudo usermod -s "$2" "$1"
}

ensure_fish() {
  ensure_fish_shell "after dnf install"
}

# Install or upgrade hyprmoncfg from its upstream GitHub release rpm (the old
# paolino/hyprmoncfg COPR stalled at 1.17.0, before wake-recovery fixes).
# Every install step stops explicitly: ensure_hyprmoncfg calls this before `||`,
# where bash ignores set -e, so a failed checksum would otherwise reach dnf.
install_hyprmoncfg() (
  local release_base="${HYPRMONCFG_RELEASE_BASE:-https://github.com/crmne/hyprmoncfg/releases/latest/download}"
  local arch="${HYPRMONCFG_ARCH:-$(uname -m)}"
  local work=""
  trap '[[ -z "${work}" ]] || rm -rf "${work}"' EXIT

  retire_copr() {
    if dnf copr list 2>/dev/null | grep -qE '/paolino/hyprmoncfg( |$)'; then
      log "Removing the stale paolino/hyprmoncfg COPR (upstream rpm is the source now)..."
      sudo dnf -y copr remove paolino/hyprmoncfg || log_warn "Could not remove the paolino/hyprmoncfg COPR; remove it by hand."
    fi
  }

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
    retire_copr
    return 0
  fi

  log "Installing hyprmoncfg ${latest} (installed: ${installed:-none})..."
  curl -fsSL --max-time 120 -o "${work}/${rpm_name}" "${release_base}/${rpm_name}" \
    || { log_error "Could not download ${rpm_name}."; return 1; }
  (cd "${work}" && awk -v f="${rpm_name}" '$2 == f { print; found = 1 } END { exit !found }' checksums | sha256sum -c --quiet -) \
    || { log_error "${rpm_name} does not match its published checksum; not installing it."; return 1; }
  sudo dnf install -y "${work}/${rpm_name}" || return 1
  retire_copr
  if systemctl --user is-active --quiet hyprmoncfgd.service 2>/dev/null; then
    systemctl --user daemon-reload || return 1
    systemctl --user restart hyprmoncfgd.service || return 1
  fi
  log_success "hyprmoncfg ${latest} installed."
)

ensure_hyprmoncfg() {
  # After install_queued_packages: the rpm requires hyprland. Not fatal.
  install_hyprmoncfg \
    || log_warn "hyprmoncfg install failed; re-run linux/bootstrap.sh."
}

# Syncs wallpapers from github.com/vishnukg/wallpapers into ~/.local/share/wallpapers.
# Optional: warns and returns 0 when offline. Tries SSH first, falling back to HTTPS.
sync_wallpapers() {
  local wallpapers_dir="${HOME}/.local/share/wallpapers"
  local ssh_url="git@github.com:vishnukg/wallpapers.git"
  local https_url="https://github.com/vishnukg/wallpapers.git"

  if [[ -L "${wallpapers_dir}" && "$(readlink "${wallpapers_dir}")" == */shared/wallpaper ]]; then
    log "Removing the old initd wallpaper link..."
    rm "${wallpapers_dir}"
  fi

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

update_firmware() {
  # BIOS, SSD, dock and Thunderbolt firmware via LVFS. --no-reboot-check stages
  # UEFI capsules for next boot instead of rebooting mid-script. Exit 2 = no updates.
  if ! command -v fwupdmgr >/dev/null 2>&1; then
    log_warn "fwupdmgr not found; skipping firmware updates."
    return
  fi
  log "Checking firmware updates..."
  local status=0
  sudo fwupdmgr refresh >/dev/null 2>&1 || status=$?
  [[ "${status}" == 0 || "${status}" == 2 ]] || log_warn "Firmware metadata refresh failed (exit ${status}); using cached metadata."
  status=0
  sudo fwupdmgr update --assume-yes --no-reboot-check --no-unreported-check || status=$?
  case "${status}" in
    0) log_success "Firmware updated. A pending UEFI update applies on the next reboot." ;;
    2) log_success "Firmware already up to date." ;;
    *) log_warn "Firmware update failed (exit ${status}); see fwupdmgr get-updates." ;;
  esac
}

update_platform() {
  local from_bootstrap="${1:-0}"

  require_command dnf "to update Fedora packages"

  log "Upgrading dnf packages..."
  sudo dnf upgrade --refresh --setopt=install_weak_deps=False -y

  log "Removing obsolete packages..."
  sudo dnf autoremove -y

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    log "Updating hyprmoncfg from its upstream release..."
    ensure_hyprmoncfg
  fi

  update_firmware

  # mise.run installs to ~/.local/bin; non-fish shells or SSH commands may omit it.
  prepend_local_bin

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools linux --self-update --from-bootstrap
  else
    update_shared_tools linux --self-update

    log "Updating wallpapers..."
    sync_wallpapers

    log "Refreshing Firefox configuration and Ghostty desktop launcher..."
    run_node "${LINUX_DIR}/setup-apps.mjs" update
  fi

  log_success "Machine update complete."
}

main() {
  ensure_user_context
  ensure_fedora

  log_info "Backups for unmanaged configs will go under ${BACKUP_ROOT}"
  log_bootstrap_summary linux

  # Repos first, each step queueing what is missing; then one dnf transaction.
  queue_listed_packages
  ensure_video_codecs
  ensure_gh
  ensure_1password
  ensure_brave
  queue_docker
  install_queued_packages
  ensure_hyprmoncfg
  ensure_docker
  ensure_mise_local

  # gh auth comes BEFORE fonts sync, which comes BEFORE linking (berkeley-mono).
  log "Checking gh CLI authentication..."
  ensure_gh_auth

  log "Syncing licensed fonts from private repo..."
  sync_fonts

  # Before linking: ~/.ssh/config is linked only on a personal profile.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  link_managed_configs linux

  # After linking, so it can replace the old ~/.local/share/wallpapers link.
  log "Syncing wallpapers from vishnukg/wallpapers..."
  sync_wallpapers

  # After linking: keys off the ~/.ssh/config link, so personal machines only.
  sync_ssh_keys

  # Trust and install the shared mise toolchain right after linking.
  ensure_mise_tools
  configure_agent_statuslines

  log "Running Linux system tweaks..."
  "${LINUX_DIR}/setup.sh"

  log "Ensuring fish shell is configured..."
  ensure_fish

  run_update linux

  echo
  log_success "initd finished for Linux (profile: $(initd_profile))."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_bootstrap_cli "$@"
fi
