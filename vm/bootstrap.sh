#!/usr/bin/env bash
set -euo pipefail

# Headless VM bootstrap: the dev toolchain with no desktop. Targets Ubuntu
# 24.04+ (apt) — exe.dev's default "exeuntu" image in particular. The
# top-level dispatcher only runs it when named, since a VM and the Fedora
# desktop are both just Linux to uname:
#
#   bash bootstrap.sh vm      # or directly: bash vm/bootstrap.sh
#
# Run it interactively (`ssh -t`), so gh auth and the Git identity can prompt:
# mise resolves its ~50 GitHub-hosted tools through `gh auth token`, and an
# unauthenticated install runs into GitHub's 60-requests-an-hour API limit.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VM_DIR="${ROOT_DIR}/vm"
SHARED_DIR="${ROOT_DIR}/shared"

PACKAGES_FILE="${VM_DIR}/packages.txt"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/logging.sh"
# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/profile.sh"

APT_UPDATED=0

ensure_user_context() {
  if [[ "${EUID}" == "0" ]]; then
    log_error "Do not run bootstrap with sudo. It manages files and the login shell for your normal user."
    exit 1
  fi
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
  [[ -f "${PACKAGES_FILE}" ]] || { log_error "Missing ${PACKAGES_FILE}"; exit 1; }

  local packages=() missing=() pkg
  # Strip comments and blank lines.
  while IFS= read -r pkg; do
    pkg="${pkg%%#*}"
    pkg="${pkg// /}"
    [[ -z "${pkg}" ]] && continue
    packages+=("${pkg}")
  done < "${PACKAGES_FILE}"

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
# eMudhra intermediates whose private keys can be recovered from the public
# certificates (https://emudhra.we-have-a-problem.com/, LP #2171507) chain to
# emSign ECC Root CA - G3 and, through Sectigo cross-signs, to AAA Certificate
# Services (Comodo_AAA_Services_root) - both paths, so both roots. Ubuntu
# dropped both in ca-certificates 20260816ubuntu0.24.04.1.
DISTRUSTED_ROOTS=(emSign_ECC_Root_CA_-_G3 Comodo_AAA_Services_root)
CERTS_DIR=/etc/ssl/certs

# install_packages skips anything already present, and every image ships
# ca-certificates - so without this a new VM keeps whatever trust store its
# image was built with, however stale. Runs before the first curl.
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

# exe.dev's image masks the apt timers and unattended-upgrades, so without this
# a VM gets security fixes only when vm/update.sh is run by hand. #clear drops
# the stock origin list (which also carries the release pocket) so only the
# security pockets install unattended; everything else still waits for
# vm/update.sh. apt reads apt.conf.d in name order, digits before letters, so
# the zz- prefix is what puts this after the image's docker-disable-periodic-update,
# whose APT::Periodic::Enable "0" would otherwise switch the timers off again.
SECURITY_UPDATES_CONF=/etc/apt/apt.conf.d/zz-initd-security-updates
SECURITY_UPDATE_UNITS=(apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service)

ensure_security_updates() {
  apt_installed unattended-upgrades || apt_install unattended-upgrades

  sudo tee "${SECURITY_UPDATES_CONF}" >/dev/null <<'EOF'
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
  sudo systemctl unmask "${SECURITY_UPDATE_UNITS[@]}"
  sudo systemctl enable --now "${SECURITY_UPDATE_UNITS[@]}"
  log_success "Unattended security updates enabled."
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
  sudo add-apt-repository -y ppa:fish-shell/release-4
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

ensure_mise() {
  # mise.run installs to ~/.local/bin. Put it on PATH before the check so a
  # re-run from a shell that lacks it doesn't reinstall over the existing one.
  export PATH="${HOME}/.local/bin:${PATH}"
  if command -v mise >/dev/null 2>&1; then
    log_success "mise already installed."
    return
  fi

  require_command curl "to install mise"
  log "Installing mise from mise.run..."
  curl -fsSL --max-time 60 https://mise.run | sh
  require_command mise "after mise.run install"
}

ensure_gh_auth() {
  if gh auth token >/dev/null 2>&1; then
    log_success "gh auth check done."
    return
  fi
  if [[ ! -t 0 ]]; then
    log_warn "gh CLI is not authenticated, and bootstrap is not running interactively."
    log_info "Run gh auth login later, then re-run vm/bootstrap.sh."
    return
  fi
  log "Authenticating gh CLI..."
  gh auth login || log_warn "gh auth login did not complete; continuing without it (private fonts and GitHub-hosted tools may be skipped)."
}

# GitHub's published ed25519 host key fingerprint:
# https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
GITHUB_ED25519_FINGERPRINT="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"

# admin:public_key is needed once, to register this box's key. Kept, it would
# let anyone who got into the box (gh's token is plain text here, with no
# keyring) add their own key to the account and outlive a rebuild, so it is
# handed back as soon as the key works. gh refresh is a browser device-code
# flow, so a non-interactive run only warns.
drop_key_scope() {
  gh auth status -h github.com 2>&1 | grep -q "admin:public_key" || return 0
  if [[ ! -t 0 ]]; then
    log_warn "gh's token still holds admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
    return 0
  fi
  log "Handing back gh's admin:public_key scope (no longer needed)..."
  gh auth refresh -h github.com -r admin:public_key \
    || log_warn "Could not drop admin:public_key; run: gh auth refresh -h github.com -r admin:public_key"
}

# Git over SSH with a key that belongs to this box alone, so it can be revoked
# on GitHub without touching any other machine. `gh auth login` alone is not
# enough: ~/.gitconfig is the tracked shared config, so gh's credential helper
# never lands in it and HTTPS git stays read-only.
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
    # Both `|| true`: offline, keyscan and keygen fail, and under pipefail that
    # would end the run here with no message instead of the error below.
    fingerprint="$(ssh-keygen -lf - <<< "${scanned}" 2>/dev/null | awk '{print $2}' || true)"
    if [[ "${fingerprint}" != "${GITHUB_ED25519_FINGERPRINT}" ]]; then
      log_error "github.com host key fingerprint ${fingerprint:-<none>} does not match GitHub's published one."
      return 1
    fi
    printf '%s\n' "${scanned}" >> "${HOME}/.ssh/known_hosts"
    log_success "Trusted github.com's verified host key."
  fi

  # GitHub answers -T with exit 1 either way; only the greeting proves the key
  # works. Captured first, not piped: under pipefail ssh's 1 would sink grep's 0.
  local greeting
  greeting="$(ssh -T -o BatchMode=yes git@github.com </dev/null 2>&1 || true)"
  if [[ "${greeting}" == *'successfully authenticated'* ]]; then
    log_success "GitHub accepts this VM's SSH key."
    drop_key_scope
  elif [[ ! -t 0 ]]; then
    log_warn "This VM's SSH key is not on GitHub, and bootstrap is not running interactively."
    log_info "Add ${key}.pub at github.com/settings/keys, then re-run vm/bootstrap.sh."
    return
  else
    log "Adding this VM's SSH key to GitHub (gh asks once for the admin:public_key scope)..."
    if ! gh auth refresh -h github.com -s admin:public_key \
      || ! gh ssh-key add "${key}.pub" --title "$(hostname) (initd vm)" --type authentication; then
      log_warn "Could not add ${key}.pub to GitHub; leaving origin as it is."
      log_info "Add it at github.com/settings/keys, then re-run vm/bootstrap.sh."
      return
    fi
    drop_key_scope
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

ensure_fish() {
  require_command fish "after the fish install"

  local fish_path
  fish_path="$(command -v fish)"
  local account_name="${USER:-$(id -un)}"

  if ! grep -qxF "${fish_path}" /etc/shells; then
    log "Adding ${fish_path} to /etc/shells."
    printf '%s\n' "${fish_path}" | sudo tee -a /etc/shells >/dev/null
  else
    log_success "fish already in /etc/shells."
  fi

  local login_shell
  login_shell="$(getent passwd "${account_name}" | cut -d: -f7)"
  if [[ "${login_shell}" != "${fish_path}" ]]; then
    log "Setting fish as default shell for ${account_name}."
    sudo chsh -s "${fish_path}" "${account_name}"
  else
    log_success "fish is already the default shell."
  fi

  # stdin is /dev/null because fisher reads plugin names from any non-tty stdin
  # and waits for EOF: a piped or scripted bootstrap would hang here forever.
  log "Syncing fisher plugins..."
  GITHUB_TOKEN="$(gh auth token --hostname github.com 2>/dev/null || true)" fish -c "
    if not functions -q fisher
      curl -fsSL --max-time 30 https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source
      fisher install jorgebucaran/fisher
    end
    fisher update
  " </dev/null \
    || log_warn "fisher plugin sync failed (offline?); re-run bootstrap or 'fisher update' later."
}

# node@lts is named explicitly, as in shared/lib/link.sh: a bare
# `mise exec --` first installs every missing tool in the global config.
run_node() {
  mise -C "${ROOT_DIR}" exec node@lts -- node "$@"
}

setup_git_profile() {
  local local_gitconfig="${SHARED_DIR}/configs/git/local.gitconfig"
  local existing_email
  existing_email="$(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git config --file "${local_gitconfig}" user.email 2>/dev/null || true)"

  if [[ -n "${existing_email}" ]]; then
    log_success "Git identity already configured (email: ${existing_email})."
    return
  fi
  if [[ ! -t 0 ]]; then
    log_warn "Git identity needs setup, but bootstrap is not running interactively."
    log_info "Run node shared/lib/git-profile.mjs personal or work later."
    return
  fi

  log "Setting up Git identity..."
  run_node "${SHARED_DIR}/lib/git-profile.mjs"
}

run_update() {
  # Every bootstrap ends with a full upgrade (OS packages, mise tools; see
  # vm/update.sh): bootstrap itself only installs what is missing. Not
  # fatal, so a failed upgrade still leaves a set-up machine.
  log "Running vm/update.sh..."
  "${ROOT_DIR}/vm/update.sh" || log_warn "vm/update.sh failed; re-run it on its own."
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
  ensure_mise

  # Before mise install: github.credential_command is `gh auth token`.
  log "Checking gh CLI authentication..."
  ensure_gh_auth

  log "Checking GitHub SSH access..."
  ensure_github_ssh

  # Before linking, as on macOS and Linux, and before the long mise install so
  # every prompt (gh auth, the SSH key, this) comes first and the rest runs
  # unattended. Gets node through mise exec, so it needs no mise install yet.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  "${SHARED_DIR}/lib/link.sh" vm

  log "Configuring Claude Code's statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/claude-statusline.mjs"

  log "Configuring the Antigravity CLI statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/agy-statusline.mjs"

  log "Ensuring fish shell is configured..."
  ensure_fish

  log "Trusting shared mise config."
  mise -C "${ROOT_DIR}" trust "${SHARED_DIR}/configs/mise/.config/mise/config.toml"

  log "Installing shared runtimes and LSP tooling with mise..."
  # Not fatal: one tool failing to download (or GitHub rate-limiting a run
  # without gh auth) must not skip the local steps after it. Re-run to finish.
  mise -C "${ROOT_DIR}" install --yes \
    || log_warn "mise install did not finish; re-run 'mise install' (after gh auth login if GitHub rate-limited it)."

  run_update

  echo
  log_success "initd finished for the VM (profile: $(initd_profile)). Reconnect to land in fish + tmux."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
