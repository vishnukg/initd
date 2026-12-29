#!/usr/bin/env bash
set -euo pipefail

# Headless Ubuntu VM-specific hooks invoked by mise bootstrap ([bootstrap.hooks]
# in shared/configs/mise/.config/mise/config.vm.toml). Everything declarative
# (apt config, fish PPA, gh deb822 source, apt packages, unattended-upgrades
# security config + timers, Fish login shell, CLI dotfiles) lives in
# config.vm.toml. Sourceable for tests.

ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SHARED_DIR="${SHARED_DIR:-${ROOT_DIR}/shared}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/bootstrap.sh"

APT_UPDATED=0

apt_update() {
  [[ "${APT_UPDATED}" == 1 ]] && return
  sudo apt-get -o DPkg::Lock::Timeout=300 update -q
  APT_UPDATED=1
}

apt_install() {
  apt_update
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends "$@"
}

# ── Legacy apt source handoff (pre-mise bootstrap VMs) ────────────────────────
# Old vm/bootstrap.sh wrote github-cli.list (external keyring) and used
# add-apt-repository for fish-shell/release-4. If those stay beside mise's
# deb822 [bootstrap.apt.sources] files, apt fails with conflicting Signed-By.
APT_SOURCES_DIR=/etc/apt/sources.list.d
APT_KEYRINGS_DIR=/etc/apt/keyrings

retire_legacy_apt_sources() {
  local removed=0
  local gh_list="${APT_SOURCES_DIR}/github-cli.list"
  if [[ -f "${gh_list}" ]] && grep -q 'cli\.github\.com/packages' "${gh_list}" 2>/dev/null; then
    log "Removing legacy ${gh_list} before mise manages github-cli.sources..."
    sudo rm -f "${gh_list}" "${APT_KEYRINGS_DIR}/githubcli-archive-keyring.gpg"
    removed=1
  fi

  local fish_legacy
  shopt -s nullglob
  for fish_legacy in "${APT_SOURCES_DIR}"/fish-shell-ubuntu-release-4-*.sources \
                     "${APT_SOURCES_DIR}"/fish-shell-ubuntu-release-4-*.list; do
    log "Removing legacy ${fish_legacy} before mise manages fish.sources..."
    sudo rm -f "${fish_legacy}"
    removed=1
  done
  shopt -u nullglob

  [[ "${removed}" == 0 ]] || log_success "Retired legacy apt source file(s)."
}

# ── CA trust store guard ──────────────────────────────────────────────────────
# Roots distrusted after a CA key compromise, by their /etc/ssl/certs name.
# eMudhra intermediates (LP #2171507) chain to emSign ECC Root CA - G3 and,
# through Sectigo cross-signs, to AAA Certificate Services.
DISTRUSTED_ROOTS=(emSign_ECC_Root_CA_-_G3 Comodo_AAA_Services_root)
CERTS_DIR=/etc/ssl/certs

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

# ── Docker (conditional: exeuntu ships Docker already) ────────────────────────
ensure_docker() {
  local account_name="${USER:-$(id -un)}"

  if command -v docker >/dev/null 2>&1; then
    log_success "Docker already installed."
  else
    log "Installing Docker from Ubuntu's repos..."
    apt_install docker.io docker-compose-v2 docker-buildx
    log_success "Docker installed."
  fi

  if grep -qw docker <<<"$(id -nG "${account_name}")"; then
    log_success "${account_name} already belongs to the docker group."
  else
    sudo usermod -aG docker "${account_name}"
    log_warn "Added ${account_name} to the docker group. Reconnect before using Docker without sudo."
  fi
}

# ── Per-box GitHub SSH key + scoped gh token dance ────────────────────────────
GITHUB_ED25519_FINGERPRINT="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"

drop_key_scope() {
  # Not a pipe: grep -q exits at the match, and under pipefail gh's SIGPIPE
  # would then read as "scope absent" and leave the token over-privileged.
  grep -q "admin:public_key" <<<"$(gh auth status -h github.com 2>&1)" || return 0
  if ! is_interactive; then
    log_warn "gh's token still holds admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
    return 0
  fi
  log "Handing back gh's admin:public_key scope (no longer needed)..."
  gh auth refresh -h github.com -r admin:public_key \
    || log_warn "Could not drop admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
}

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

# ── Upstream tmux-builds release into ~/.local/bin ────────────────────────────
# Ubuntu 24.04 apt ships 3.4 (no synchronized output), and putting tmux in mise
# [tools] would route tmux hooks through a ~34 ms shim.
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

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  prepend_local_bin
  case "${1:-}" in
    pre-packages)
      retire_legacy_apt_sources
      ensure_trust_store
      ;;
    trust-store) ensure_trust_store ;;
    docker)      ensure_docker ;;
    github-ssh)  ensure_github_ssh ;;
    tmux)        ensure_tmux ;;
    *)
      printf 'Usage: %s <pre-packages|trust-store|docker|github-ssh|tmux>\n' "${0##*/}" >&2
      exit 1
      ;;
  esac
fi
