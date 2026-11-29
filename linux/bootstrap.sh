#!/usr/bin/env bash
set -euo pipefail

# Linux platform bootstrap. Invoked by the top-level dispatcher for `linux`,
# or on Linux when no platform is named.
# Targets Fedora Workstation 44+ (dnf5). Several packages (Hyprland ecosystem,
# hyprmoncfg, and Ghostty) aren't in Fedora's official repos and are pulled
# from COPR; see queue_listed_packages below for which.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINUX_DIR="${ROOT_DIR}/linux"
SHARED_DIR="${ROOT_DIR}/shared"

PACKAGES_FILE="${LINUX_DIR}/packages.txt"

export BACKUP_ROOT="${BACKUP_ROOT:-${HOME}/.config/initd-backups/$(date +%Y%m%d%H%M%S).$$}"

# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/logging.sh"
# shellcheck disable=SC1091
source "${SHARED_DIR}/lib/profile.sh"

ensure_user_context() {
  if [[ "${EUID}" == "0" ]]; then
    log_error "Do not run bootstrap with sudo. It manages files and the login shell for your normal user."
    exit 1
  fi
}

ensure_fedora() {
  if [[ ! -f /etc/fedora-release ]]; then
    log_error "linux/bootstrap.sh only supports Fedora."
    exit 1
  fi
  require_command dnf "to install Fedora packages"
}

# ── Package queue ─────────────────────────────────────────────────────────────
# Every package step below only *queues* what is missing (and adds any repo it
# needs); install_queued_packages then resolves the lot in ONE dnf transaction.
# A fresh machine used to make ~11 separate dnf calls, each re-loading and
# re-solving metadata for every enabled repo. Repos must therefore all be
# added before install_queued_packages runs — the queue functions do that.
DNF_QUEUE=()

# Prints the arguments that are not installed, one per line, from a single
# `rpm -q` (52 forked rpm -q calls took ~1 s; one takes ~0.1 s). rpm reports
# each absent name as "package NAME is not installed" on stdout and exits
# non-zero, which is expected here.
missing_rpms() {
  [[ "$#" -gt 0 ]] || return 0
  rpm -q "$@" 2>/dev/null | sed -n 's/^package \(.*\) is not installed$/\1/p' || true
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
  # --setopt=install_weak_deps=False: the queue is meant to be the exact,
  # curated set of packages installed — not that plus whatever every
  # package's Recommends happens to pull in transaction-wide (nwg-bar and
  # nwg-panel have been observed sneaking in this way).
  sudo dnf install -y --setopt=install_weak_deps=False "${DNF_QUEUE[@]}"
  DNF_QUEUE=()
  log_success "dnf packages installed."
}

queue_docker() {
  local docker_repo=/etc/yum.repos.d/docker-ce.repo

  # Docker's packages include its own compatible containerd. Do not silently
  # remove a user's existing runtime, containers, or Docker-compatible tools.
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

  # docker.socket, not docker.service: the daemon is socket-activated so it
  # starts on the first docker command instead of idling at ~130 MB (dockerd
  # plus containerd) through every session. `enable --now docker` would resolve
  # to docker.service and pin it running, undoing that. containerd is
  # WantedBy=docker.service, so it follows on activation with no entry here.
  #
  # Quickshell's bar would defeat this if it ran `docker ps` unconditionally,
  # since every call wakes the daemon; shell.qml only polls while
  # /run/docker.pid exists (dockerd writes it on start, removes it on exit) —
  # see linux/configs/quickshell/shell.qml.
  # Preserve running containers on re-runs; socket activation applies on the
  # next boot without stopping a daemon that is already serving work.
  # Checked first so a fully set-up re-run needs no sudo here at all.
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
  # `dnf copr list` prints every repo it knows about, including ones that were
  # later disabled ("…/owner/name (disabled)"). Only an enabled line counts,
  # otherwise a disabled COPR is skipped here and its packages fail to resolve.
  local enabled
  enabled="$(dnf copr list 2>/dev/null | grep -v '(disabled)' || true)"
  local copr
  for copr in "$@"; do
    # Anchored: a bare substring match would let owner/name-git count as owner/name.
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
  # Fedora's Intel driver omits H.264/HEVC. RPM Fusion supplies the full
  # driver and FFmpeg codecs; keep replacements scoped to these packages.
  # Every step is checked first, so a re-run on a configured machine makes
  # no sudo/dnf calls at all. The repos are set up here, immediately, because
  # the queued packages resolve from them; the packages themselves are queued
  # for install_queued_packages.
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

  # The Intel driver only helps Intel graphics; other GPUs still get the
  # FFmpeg codecs below. The swap stays its own transaction: it replaces an
  # installed package, which a plain install of intel-media-driver would
  # conflict with.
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
  [[ -f "${PACKAGES_FILE}" ]] || { log_error "Missing ${PACKAGES_FILE}"; exit 1; }

  # Fedora's own repos don't carry the Hyprland ecosystem or Ghostty. Enable
  # their COPRs before resolving packages.txt. (hyprmoncfg used to come from a
  # third COPR, paolino/hyprmoncfg, which stalled at 1.17.0; it is installed
  # from its upstream release rpm by ensure_hyprmoncfg instead.)
  ensure_coprs "sdegler/hyprland" "scottames/ghostty"

  local packages=() pkg before="${#DNF_QUEUE[@]}"
  # Strip comments and blank lines.
  while IFS= read -r pkg; do
    pkg="${pkg%%#*}"
    pkg="${pkg// /}"
    [[ -z "${pkg}" ]] && continue
    packages+=("${pkg}")
  done < "${PACKAGES_FILE}"

  queue_packages "${packages[@]}"
  if [[ "${#DNF_QUEUE[@]}" -eq "${before}" ]]; then
    log_success "All ${#packages[@]} packages.txt packages already installed."
  fi

  # Fedora's "development-tools" group is VCS/doc tooling (git, doxygen,
  # subversion); "c-development" is the actual build-essential equivalent
  # (gcc, gcc-c++, make, binutils, autoconf, automake, ...). dnf5 installs a
  # group named as @group in the same transaction as plain packages.
  # rpm -q is local; `dnf group info` as a normal user loads every repo's
  # metadata into a per-user cache, a network round trip on most re-runs.
  if rpm -q gcc gcc-c++ make >/dev/null 2>&1; then
    log_success "C Development Tools group already installed."
  else
    DNF_QUEUE+=("@c-development")
  fi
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

ensure_gh() {
  if command -v gh >/dev/null 2>&1; then
    log_success "gh CLI already installed."
    return
  fi
  # Per https://github.com/cli/cli/blob/trunk/docs/install_linux.md. dnf5's
  # addrepo refuses to overwrite an existing repo file, so skip it when gh was
  # removed but its repo left behind — otherwise bootstrap aborts here.
  if [[ ! -f /etc/yum.repos.d/gh-cli.repo ]]; then
    sudo dnf config-manager addrepo --from-repofile=https://cli.github.com/packages/rpm/gh-cli.repo
  fi
  DNF_QUEUE+=(gh)
  log "Queued gh CLI from its official dnf repo."
}

ensure_1password() {
  if command -v 1password >/dev/null 2>&1; then
    log_success "1Password already installed."
    return
  fi

  # 1Password is proprietary — not in Fedora's repos. Official dnf repo per
  # https://support.1password.com/install-linux/#rhel-fedora-or-centos
  require_command curl "to fetch the 1Password signing key"

  sudo rpm --import https://downloads.1password.com/linux/keys/1password.asc
  sudo tee /etc/yum.repos.d/1password.repo >/dev/null <<'EOF'
[1password]
name=1Password Stable Channel
baseurl=https://downloads.1password.com/linux/rpm/stable/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey="https://downloads.1password.com/linux/keys/1password.asc"
EOF

  DNF_QUEUE+=(1password)
  log "Queued 1Password from its official dnf repo."
}

ensure_brave() {
  if command -v brave-browser >/dev/null 2>&1; then
    log_success "Brave already installed."
    return
  fi

  # Not in Fedora's repos. Official rpm repo per https://brave.com/linux/
  # (the same file `dnf config-manager addrepo --from-repofile` would fetch,
  # written here so the key and URL are pinned in the repo).
  sudo rpm --import https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
  sudo tee /etc/yum.repos.d/brave-browser.repo >/dev/null <<'EOF'
[brave-browser]
name=Brave Browser
enabled=1
gpgcheck=1
gpgkey=https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
baseurl=https://brave-browser-rpm-release.s3.brave.com/$basearch
EOF

  DNF_QUEUE+=(brave-browser)
  log "Queued Brave from its official dnf repo."
}

ensure_gh_auth() {
  if gh auth token >/dev/null 2>&1; then
    log_success "gh auth check done."
    return
  fi
  if [[ ! -t 0 ]]; then
    log_warn "gh CLI is not authenticated, and bootstrap is not running interactively."
    log_info "Run gh auth login later, then re-run bootstrap.sh."
    return
  fi
  log "Authenticating gh CLI..."
  gh auth login || log_warn "gh auth login did not complete; continuing without it (private fonts and GitHub-hosted tools may be skipped)."
}

ensure_fish() {
  require_command fish "after dnf install"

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
    # usermod, not chsh: Fedora ships chsh in util-linux-user, which is not
    # guaranteed on a fresh install; usermod is shadow-utils, always present.
    sudo usermod -s "${fish_path}" "${account_name}"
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
# `mise exec --` first installs every missing tool in the global config, so
# the statusLine step would silently become the whole toolchain install, and
# one failing tool would abort bootstrap before setup.sh and fish ever ran.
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

ensure_hyprmoncfg() {
  # After install_queued_packages: the rpm requires hyprland. Upstream's
  # release rpm, not a COPR; the why is at the top of the script. Not fatal,
  # so a machine without GitHub access still finishes bootstrap.
  "${ROOT_DIR}/linux/scripts/hyprmoncfg-install.sh" \
    || log_warn "hyprmoncfg install failed; re-run linux/scripts/hyprmoncfg-install.sh."
}

run_update() {
  # Every bootstrap ends with a full upgrade (OS packages, mise tools; see
  # linux/update.sh): bootstrap itself only installs what is missing. Not
  # fatal, so a failed upgrade still leaves a set-up machine.
  log "Running linux/update.sh..."
  "${ROOT_DIR}/linux/update.sh" || log_warn "linux/update.sh failed; re-run it on its own."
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
  ensure_mise

  # gh auth comes BEFORE the fonts sync, which comes BEFORE link.sh:
  # linux/managed-links.sh only appends the font link when
  # shared/fonts/berkeley-mono exists, and a fresh interactive bootstrap should
  # get the fonts (and their link) in this same run. Both steps degrade
  # gracefully when auth is impossible (non-interactive: ensure_gh_auth warns
  # and returns, fonts.sh then warns and skips — re-run after gh auth login).
  log "Checking gh CLI authentication..."
  ensure_gh_auth

  log "Syncing licensed fonts from private repo..."
  "${SHARED_DIR}/lib/fonts.sh"

  # Before linking: ~/.ssh/config is linked only on a personal profile.
  setup_git_profile

  log "Linking managed configs into ${HOME}..."
  "${SHARED_DIR}/lib/link.sh" linux

  # After linking, so it can replace the old ~/.local/share/wallpapers link.
  log "Syncing wallpapers from vishnukg/wallpapers..."
  "${LINUX_DIR}/scripts/wallpapers.sh"

  # After linking: it keys off the ~/.ssh/config link, so personal machines only.
  "${SHARED_DIR}/lib/ssh-keys.sh"

  log "Configuring Claude Code's statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/claude-statusline.mjs"

  log "Configuring the Antigravity CLI statusLine hook for the tmux usage pill..."
  run_node "${SHARED_DIR}/lib/agy-statusline.mjs"

  log "Running Linux system tweaks..."
  "${LINUX_DIR}/setup.sh"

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
  log_success "initd finished for Linux (profile: $(initd_profile))."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
