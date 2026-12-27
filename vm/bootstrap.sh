#!/usr/bin/env bash
set -euo pipefail

# Headless VM bootstrap & updater: the dev toolchain with no desktop. Targets
# Ubuntu 24.04+ (apt) — exe.dev's default "exeuntu" image in particular.
#
#   bash bootstrap.sh vm          # full bootstrap
#   bash update.sh vm             # update packages, tmux, mise, links, hooks
#
# Run bootstrap interactively (`ssh -t`), so gh auth and the Git identity can
# prompt: mise resolves its GitHub-hosted tools through `gh auth token`.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VM_DIR="${ROOT_DIR}/vm"
SHARED_DIR="${ROOT_DIR}/shared"

PACKAGES_FILE="${VM_DIR}/packages.txt"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

APT_UPDATED=0

usage() {
  cat <<EOF
Usage: ${0##*/} [--update]

Bootstrap or update a headless Ubuntu VM (apt, tmux, mise, links, hooks).

Options:
  --update    Update apt packages, tmux, mise tools, links, hooks, and plugins only.
  -h, --help  Show this help.
EOF
}

ensure_ubuntu() {
  local id=""
  # shellcheck disable=SC1091
  [[ -f /etc/os-release ]] && id="$(. /etc/os-release && printf '%s' "${ID:-}")"
  if [[ "${id}" != "ubuntu" ]]; then
    log_error "vm/bootstrap.sh only supports Ubuntu (found: ${id:-unknown})."
    exit 1
  fi
  require_command apt-get "to install Ubuntu packages"
}

apt_installed() {
  dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'
}

# One `apt-get update` per run, however many steps need a fresh index.
# Every apt-get call waits up to 5 min for the dpkg lock: on a fresh VM
# cloud-init and unattended-upgrades often hold it for the first minutes.
apt_update() {
  [[ "${APT_UPDATED}" == 1 ]] && return
  sudo apt-get -o DPkg::Lock::Timeout=300 update -q
  APT_UPDATED=1
}

apt_install() {
  apt_update
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends "$@"
}

install_packages() {
  local packages=() missing=() pkg list
  # Captured first: a failure inside `< <(...)` would not stop bootstrap.
  list="$(read_package_list "${PACKAGES_FILE}")"
  while IFS= read -r pkg; do
    packages+=("${pkg}")
  done <<< "${list}"

  for pkg in "${packages[@]}"; do
    apt_installed "${pkg}" || missing+=("${pkg}")
  done

  if [[ "${#missing[@]}" -eq 0 ]]; then
    log_success "All ${#packages[@]} apt packages already installed."
  else
    log "Installing ${#missing[@]} apt package(s): ${missing[*]}"
    apt_install "${missing[@]}"
    log_success "apt packages installed."
  fi
}

# Roots distrusted after a CA key compromise, by their /etc/ssl/certs name.
# eMudhra intermediates (LP #2171507) chain to emSign ECC Root CA - G3 and,
# through Sectigo cross-signs, to AAA Certificate Services.
DISTRUSTED_ROOTS=(emSign_ECC_Root_CA_-_G3 Comodo_AAA_Services_root)
CERTS_DIR=/etc/ssl/certs

# install_packages skips anything already present, and every image ships
# ca-certificates — upgrade it before the first curl.
ensure_trust_store() {
  log "Upgrading ca-certificates to the archive's latest..."
  apt_update
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -q --only-upgrade ca-certificates

  local root trusted=()
  for root in "${DISTRUSTED_ROOTS[@]}"; do
    [[ -e "${CERTS_DIR}/${root}.pem" ]] && trusted+=("${root}")
  done
  if [[ "${#trusted[@]}" -gt 0 ]]; then
    log_error "The system trust store still trusts compromised root(s): ${trusted[*]}"
    log_info "Upgrade ca-certificates (or blocklist them with ! in /etc/ca-certificates.conf and run update-ca-certificates), then re-run."
    exit 1
  fi
  log_success "System trust store is current."
}

# exe.dev's image masks apt timers and unattended-upgrades; re-enable them for
# security pockets only. zz- sorts after docker-disable-periodic-update.
SECURITY_UPDATES_CONF=/etc/apt/apt.conf.d/zz-initd-security-updates
SECURITY_UPDATE_UNITS=(apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service)

ensure_security_updates() {
  apt_installed unattended-upgrades || apt_install unattended-upgrades

  local desired
  desired=$(cat <<'EOF'
// Written by initd vm/bootstrap.sh: install security fixes unattended, daily.
APT::Periodic::Enable "1";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
#clear Unattended-Upgrade::Allowed-Origins;
Unattended-Upgrade::Allowed-Origins {
  "${distro_id}:${distro_codename}-security";
  "${distro_id}ESMApps:${distro_codename}-apps-security";
  "${distro_id}ESM:${distro_codename}-infra-security";
};
EOF
)

  local changed=0
  if [[ ! -f "${SECURITY_UPDATES_CONF}" ]] || ! cmp -s <(printf '%s\n' "${desired}") "${SECURITY_UPDATES_CONF}"; then
    printf '%s\n' "${desired}" | sudo tee "${SECURITY_UPDATES_CONF}" >/dev/null
    changed=1
  fi

  local unit state to_unmask=() to_enable=()
  for unit in "${SECURITY_UPDATE_UNITS[@]}"; do
    state="$(systemctl is-enabled "${unit}" 2>/dev/null || true)"
    if [[ "${state}" == masked ]]; then
      to_unmask+=("${unit}")
      to_enable+=("${unit}")
    elif [[ "${state}" != enabled ]] || ! systemctl is-active --quiet "${unit}"; then
      to_enable+=("${unit}")
    fi
  done

  if [[ "${#to_unmask[@]}" -gt 0 ]]; then
    sudo systemctl unmask "${to_unmask[@]}"
    changed=1
  fi
  if [[ "${#to_enable[@]}" -gt 0 ]]; then
    sudo systemctl enable --now "${to_enable[@]}"
    changed=1
  fi

  if [[ "${changed}" -eq 1 ]]; then
    log_success "Unattended security updates enabled."
  else
    log_success "Unattended security updates already enabled."
  fi
}

ensure_fish_ppa() {
  # Ubuntu 24.04's own fish is 3.7; the shared config is written against 4.x.
  local major=0
  command -v fish >/dev/null 2>&1 && major="$(fish --version | sed -E 's/[^0-9]*([0-9]+).*/\1/')"
  if [[ "${major}" -ge 4 ]]; then
    log_success "fish $(fish --version | awk '{print $NF}') already installed."
    return
  fi

  log "Installing fish 4 from the fish-shell/release-4 PPA..."
  command -v add-apt-repository >/dev/null 2>&1 || apt_install software-properties-common
  # -n skips add-apt-repository's own unlocked apt-get update; apt_install runs
  # our DPkg::Lock::Timeout=300 update right after so apt-daily cannot race it.
  sudo add-apt-repository -y -n ppa:fish-shell/release-4
  APT_UPDATED=0
  apt_install fish
  log_success "fish installed."
}

ensure_docker() {
  local account_name="${USER:-$(id -un)}"

  # exeuntu ships Docker already; only a bare Ubuntu needs installing.
  if command -v docker >/dev/null 2>&1; then
    log_success "Docker already installed."
  else
    log "Installing Docker from Ubuntu's repos..."
    apt_install docker.io docker-compose-v2 docker-buildx
    log_success "Docker installed."
  fi

  if id -nG "${account_name}" | grep -qw docker; then
    log_success "${account_name} already belongs to the docker group."
  else
    sudo usermod -aG docker "${account_name}"
    log_warn "Added ${account_name} to the docker group. Reconnect before using Docker without sudo."
  fi
}

ensure_gh() {
  if command -v gh >/dev/null 2>&1; then
    log_success "gh CLI already installed."
    return
  fi
  # Per https://github.com/cli/cli/blob/trunk/docs/install_linux.md.
  log "Installing gh CLI from the official apt repo..."
  local keyring=/etc/apt/keyrings/githubcli-archive-keyring.gpg
  sudo mkdir -p -m 755 /etc/apt/keyrings
  curl -fsSL --max-time 60 https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | sudo tee "${keyring}" >/dev/null
  sudo chmod go+r "${keyring}"
  printf 'deb [arch=%s signed-by=%s] https://cli.github.com/packages stable main\n' \
    "$(dpkg --print-architecture)" "${keyring}" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  APT_UPDATED=0
  apt_install gh
  log_success "gh CLI installed."
}

# GitHub's published ed25519 host key fingerprint.
GITHUB_ED25519_FINGERPRINT="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"

# Hand back admin:public_key as soon as the VM's SSH key is registered.
drop_key_scope() {
  gh auth status -h github.com 2>&1 | grep -q "admin:public_key" || return 0
  if ! is_interactive; then
    log_warn "gh's token still holds admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
    return 0
  fi
  log "Handing back gh's admin:public_key scope (no longer needed)..."
  gh auth refresh -h github.com -r admin:public_key \
    || log_warn "Could not drop admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
}

# Per-box GitHub SSH key so it can be revoked without touching other machines.
ensure_github_ssh() {
  local key="${HOME}/.ssh/id_ed25519"
  mkdir -p -m 700 "${HOME}/.ssh"

  if [[ ! -f "${key}" ]]; then
    log "Generating this VM's GitHub SSH key..."
    ssh-keygen -q -t ed25519 -N "" -C "${USER:-$(id -un)}@$(hostname) github" -f "${key}"
  fi

  if ! ssh-keygen -F github.com >/dev/null 2>&1; then
    local scanned fingerprint
    scanned="$(ssh-keyscan -t ed25519 github.com 2>/dev/null || true)"
    fingerprint="$(ssh-keygen -lf - <<< "${scanned}" 2>/dev/null | awk '{print $2}' || true)"
    if [[ "${fingerprint}" != "${GITHUB_ED25519_FINGERPRINT}" ]]; then
      log_error "github.com host key fingerprint ${fingerprint:-<none>} does not match GitHub's published one."
      return 1
    fi
    printf '%s\n' "${scanned}" >> "${HOME}/.ssh/known_hosts"
    log_success "Trusted github.com's verified host key."
  fi

  local greeting
  greeting="$(ssh -T -i "${key}" -o IdentitiesOnly=yes -o BatchMode=yes git@github.com </dev/null 2>&1 || true)"
  if [[ "${greeting}" == *'successfully authenticated'* ]]; then
    log_success "GitHub accepts this VM's SSH key."
    drop_key_scope
  elif ! is_interactive; then
    log_warn "This VM's SSH key is not on GitHub, and bootstrap is not running interactively."
    log_info "Add ${key}.pub at github.com/settings/keys, then re-run vm/bootstrap.sh."
    return
  else
    log "Adding this VM's SSH key to GitHub (gh asks once for the admin:public_key scope)..."
    if ! gh auth refresh -h github.com -s admin:public_key; then
      log_warn "Could not grant admin:public_key to gh; leaving origin as it is."
      log_info "Add ${key}.pub at github.com/settings/keys, then re-run vm/bootstrap.sh."
      return
    fi
    local add_ok=1
    if ! gh ssh-key add "${key}.pub" --title "$(hostname) (initd vm)" --type authentication; then
      add_ok=0
    fi
    # Always drop admin:public_key even when ssh-key add failed (e.g. duplicate key).
    drop_key_scope
    if [[ "${add_ok}" -eq 0 ]]; then
      log_warn "Could not add ${key}.pub to GitHub; leaving origin as it is."
      log_info "Add it at github.com/settings/keys, then re-run vm/bootstrap.sh."
      return
    fi
  fi

  gh config set git_protocol ssh
  local origin
  origin="$(git -C "${ROOT_DIR}" remote get-url origin 2>/dev/null || true)"
  if [[ "${origin}" == https://github.com/* ]]; then
    origin="${origin#https://github.com/}"
    git -C "${ROOT_DIR}" remote set-url origin "git@github.com:${origin%.git}.git"
    log_success "Switched the initd checkout's origin to SSH."
  fi
}

get_login_shell() {
  getent passwd "$1" | cut -d: -f7
}

set_login_shell() {
  sudo chsh -s "$2" "$1"
}

ensure_fish() {
  ensure_fish_shell "after the fish install"
}

# Install or upgrade tmux from tmux-builds into ~/.local/bin (Ubuntu 24.04 apt
# has 3.4 without synchronized output; mise shims cost ~34 ms per call).
# Every install step stops explicitly: ensure_tmux calls this before `||`, where
# bash ignores set -e, so a failed checksum would otherwise install anyway.
install_tmux() (
  local dest="${HOME}/.local/bin/tmux"
  local minimum_release_age=$((8 * 3600))
  local arch="${INITD_TMUX_ARCH:-$(uname -m)}"
  local work=""
  trap '[[ -z "${work}" ]] || rm -rf "${work}"' EXIT

  warn_running_server() {
    local running
    running="$("${dest}" display-message -p '#{version}' 2>/dev/null || true)"
    if [[ -n "${running}" && "${running}" != "$1" ]]; then
      log_warn "The running tmux server is still ${running}. To switch: tmux kill-server (ends its sessions), then reconnect."
    fi
  }

  require_command gh "to look up the latest tmux release"
  require_command curl "to download tmux"

  case "${arch}" in
    x86_64) ;;
    aarch64|arm64) arch=arm64 ;;
    *) log_warn "tmux-builds has no linux-${arch} build; keeping the installed tmux."; return 0 ;;
  esac

  log "Checking the latest tmux release..."
  local release
  release="$(gh api repos/tmux/tmux-builds/releases/latest --hostname github.com --jq '
    .tag_name as $tag
    | (now - (.published_at | fromdateiso8601) | floor) as $age
    | .assets[]
    | select(.name == "tmux-\($tag | ltrimstr("v"))-linux-'"${arch}"'.tar.gz")
    | [$tag, $age, (.digest // "none"), .browser_download_url] | @tsv' 2>/dev/null || true)"
  if [[ -z "${release}" ]]; then
    log_warn "Could not read the tmux release (gh not signed in, or GitHub unreachable); keeping the installed tmux."
    return 0
  fi

  local tag age digest url latest installed
  IFS=$'\t' read -r tag age digest url <<< "${release}"
  latest="${tag#v}"
  installed="$("${dest}" -V 2>/dev/null | awk '{print $2}' || true)"
  if [[ "${installed}" == "${latest}" ]]; then
    log_success "tmux ${latest} already installed."
    warn_running_server "${latest}"
    return 0
  fi
  if [[ "${age}" -lt "${minimum_release_age}" ]]; then
    log_info "tmux ${latest} was released under 8 hours ago; waiting, as mise does. Keeping ${installed:-the apt tmux}."
    return 0
  fi
  if [[ "${digest}" != sha256:* ]]; then
    log_warn "The tmux ${latest} release carries no sha256 digest; keeping ${installed:-the apt tmux}."
    return 0
  fi

  log "Installing tmux ${latest} (installed: ${installed:-none})..."
  work="$(mktemp -d)" || return 1
  curl -fsSL --max-time 120 -o "${work}/tmux.tar.gz" "${url}" \
    || { log_error "Could not download tmux ${latest}."; return 1; }
  printf '%s  %s\n' "${digest#sha256:}" "${work}/tmux.tar.gz" | sha256sum -c --quiet - \
    || { log_error "tmux ${latest} does not match its published checksum; not installing it."; return 1; }
  tar -xzf "${work}/tmux.tar.gz" -C "${work}" tmux || return 1
  mkdir -p "$(dirname "${dest}")" || return 1
  # Renamed into place so a running server never fails with "Text file busy".
  install -m 755 "${work}/tmux" "${dest}.new" || return 1
  mv -f "${dest}.new" "${dest}" || return 1
  log_success "tmux ${latest} installed to ${dest}."
  warn_running_server "${latest}"
)

ensure_tmux() {
  install_tmux || log_warn "tmux install failed; re-run vm/bootstrap.sh."
}

update_platform() {
  local from_bootstrap="${1:-0}"

  require_command apt-get "to update Ubuntu packages"

  log "Upgrading apt packages..."
  sudo apt-get -o DPkg::Lock::Timeout=300 update -q
  # confdef/confold: keep a locally edited config file (sshd_config, say)
  # instead of stopping at dpkg's "keep or replace?" prompt.
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade -y -q

  log "Removing obsolete packages..."
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 autoremove -y -q

  if [[ "${from_bootstrap}" -eq 0 ]]; then
    log "Updating tmux from its upstream release..."
    ensure_tmux
  fi

  # mise.run installs to ~/.local/bin; non-interactive ssh commands may omit it.
  prepend_local_bin

  if [[ "${from_bootstrap}" -eq 1 ]]; then
    update_shared_tools vm --self-update --from-bootstrap
  else
    update_shared_tools vm --self-update
  fi

  log_success "Machine update complete."
}

main() {
  ensure_user_context
  ensure_ubuntu

  log_info "Backups for unmanaged configs will go under ${BACKUP_ROOT}"
  log_bootstrap_summary vm

  install_packages
  ensure_trust_store
  ensure_security_updates
  ensure_fish_ppa
  ensure_docker
  ensure_gh
  ensure_mise_local

  # Before mise install: github.credential_command is `gh auth token`.
  log "Checking gh CLI authentication..."
  ensure_gh_auth "vm/bootstrap.sh"

  log "Checking GitHub SSH access..."
  ensure_github_ssh

  # Before linking and before mise install so every prompt comes first.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  link_managed_configs vm

  ensure_mise_tools
  configure_agent_statuslines

  log "Installing latest tmux release..."
  ensure_tmux

  log "Ensuring fish shell is configured..."
  ensure_fish

  run_update vm

  echo
  log_success "initd finished for the VM (profile: $(initd_profile)). Reconnect to land in fish + tmux."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  dispatch_bootstrap_cli "$@"
fi
