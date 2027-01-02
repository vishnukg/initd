#!/bin/bash
# Personal kitty entry point. A failed connection must never open a host shell.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$HOME/.local/share/mise/shims:$PATH"
root="$(cd "$(dirname "$0")/.." && pwd)"

# Refuse an unrelated instance with the same name or an unsafe override.
check_instance() {
  local match
  match=$(limactl list --all-fields --format '{{.Name}}' --filter '
    .vmType == "vz" and .config.plain == true and .config.mounts == null
    and .config.networks == null and .config.networkOpts.hostLoopback == false
    and .config.ssh.forwardAgent == false and .config.propagateProxyEnv == false
  ' "$1") || return 1
  [[ "$match" == "$1" ]]
}

# What the LaunchAgents dev.mise.lima-dev and dev.mise.lima-sandbox run. Exits
# quietly before setup has created the VM: limactl would make a default one.
serve() {
  [[ -e "${LIMA_HOME:-$HOME/.lima}/$1/lima.yaml" ]] || return 0
  check_instance "$1" || { echo "Check Lima isolation settings for $1" >&2; return 1; }
  exec limactl start --foreground --tty=false "$1"
}

# Start the VM through launchd, never from here: macOS kills everything kitty
# started when kitty quits, VM included. "Running" is not enough to connect, as
# Lima also says it while the VM boots or shuts down, so wait for SSH to answer.
ensure_running() {
  local agent deadline state waiting=no
  agent="gui/$(id -u)/dev.mise.lima-$1"
  deadline=$((SECONDS + ${INITD_LIMA_TIMEOUT:-120}))
  while :; do
    state=$(limactl list --format '{{.Status}}' "$1") || return 1
    if [[ $state == Running ]]; then
      if limactl shell --workdir / "$1" -- true </dev/null >/dev/null 2>&1; then return 0; fi
    else
      if ! launchctl print "$agent" >/dev/null 2>&1; then
        echo "The LaunchAgent for $1 is not loaded. Run: mise bootstrap macos launchd-agents apply" >&2
        return 1
      fi
      # Fails when the job is already starting, which is fine.
      launchctl kickstart "$agent" >/dev/null 2>&1 || true
    fi
    if ((SECONDS >= deadline)); then echo "$1 did not start in time" >&2; return 1; fi
    if [[ $waiting == no ]]; then waiting=yes; echo "Starting $1..." >&2; fi
    sleep 1
  done
}

connect() {
  check_instance "$1" || return 1
  ensure_running "$1" || return 1
  # Fish inside the VM owns the existing atomic tmux attach/create logic. Exit 0
  # once it has run: limactl passes the guest's status on, and a last command
  # that failed in there is not a failed connection.
  limactl shell --workdir / "$1" -- /bin/sh -c 'mkdir -p "$HOME/Dev" && cd "$HOME/Dev" && test -x /usr/bin/fish && { /usr/bin/fish -l; exit 0; }'
}

setup() {
  local name=$1 created=no
  local sizing=(--name="$name" --image-variant=minimal)
  if [[ $name == sandbox ]]; then sizing+=(--cpus=2 --memory=4 --disk=40 --set 'del(.portForwards)'); fi
  if [[ ! -e "${LIMA_HOME:-$HOME/.lima}/$name/lima.yaml" ]]; then
    created=yes
    limactl start -y "${sizing[@]}" "$root/macos/configs/lima/dev.yaml"
  fi
  check_instance "$name" || { echo "Check Lima isolation settings for $name" >&2; return 1; }
  if [[ $created == no ]]; then ensure_running "$name" || return 1; fi
  # Bootstrap from the public repo. On a fresh clone, supply the local profile
  # even when it hasn't been pushed. Never send *.local.toml, keys or Git state.
  local guest=(limactl shell --workdir / "$name" -- bash)
  if ! "${guest[@]}" -c 'test -d ~/.config/initd/.git'; then
    "${guest[@]}" -se <<'GUEST'
cd "$HOME"
if ! command -v git >/dev/null || ! command -v curl >/dev/null; then
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends git curl ca-certificates
fi
git clone https://github.com/vishnukg/initd.git .config/initd
GUEST
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$root" -cf - \
      shared/configs/mise/.config/mise/{config,config.agents,config.personal,config.vm,config.lima,miserc}.toml \
      shared/configs/tmux/.config/tmux/tmux.conf shared/lib/bootstrap.sh vm/{bootstrap,hooks}.sh |
      "${guest[@]}" -c 'cd ~/.config/initd && tar -xf -'
  fi
  "${guest[@]}" -se <<'GUEST'
cd "$HOME/.config/initd"
test -f shared/configs/mise/.config/mise/config.lima.toml
touch "$HOME/.config/initd-lima"
INITD_LIMA=1 INITD_SKIP_GH_AUTH=1 bash bootstrap.sh vm
GUEST
  # Only a freshly created VM can be stopped without disrupting existing jobs.
  # Reconnect with the Docker group and Fish login shell from bootstrap.
  if [[ $created == yes ]]; then limactl stop "$name"; fi
}

action=${1:-dev}
if [[ $action == pick ]]; then
  action=$(printf '%s\n' dev sandbox | fzf --prompt='Workspace > ') || exit 0
fi
case "$action" in
  dev|sandbox)
    if [[ ! -e "${LIMA_HOME:-$HOME/.lima}/$action/lima.yaml" ]]; then setup "$action"; fi
    if ! connect "$action"; then
      echo "Could not connect to $action, or the connection was lost. Try a new window first." >&2
      echo "Lima's log: ${LIMA_HOME:-$HOME/.lima}/$action/ha.stderr.log" >&2
      echo "If it keeps failing, open macOS Terminal and run bash ~/.config/initd/macos/lima.sh setup $action" >&2
      if [[ -t 0 ]]; then read -r -p 'Press Return to close. '; fi
      exit 1
    fi ;;
  serve)
    case "${2:-}" in
      dev|sandbox) serve "$2" ;;
      *) exit 2 ;;
    esac ;;
  setup)
    case "${2:-dev}" in
      dev|sandbox) setup "${2:-dev}" ;;
      *) exit 2 ;;
    esac ;;
  *) echo "Usage: $0 [dev|sandbox|pick|setup [dev|sandbox]|serve dev|sandbox]" >&2; exit 2 ;;
esac
