# Remote dev box (exe.dev)

A remote Linux VM for dev work and Claude sessions, reached over SSH from the
personal laptops. Work machines are deliberately left out.

| | |
|---|---|
| Provider | [exe.dev](https://exe.dev), Personal plan, region `syd` |
| VM name | `videv` (`videv.exe.xyz`), image `exeuntu` (Ubuntu 24.04) |
| Login user | `exedev`, passwordless sudo |
| Local shortcut | `SUPER+t` on Linux, the videv app on a Mac (Spotlight or the Dock) |
| Web | `https://videv.exe.xyz` (port 8000); ports 3000–9999 at `https://videv.exe.xyz:<port>/`, private by default |

## How it fits together

- **`~/.ssh/config`** is linked from `shared/configs/ssh/.ssh/config`, on
  machines whose `local.gitconfig` holds the personal email only. It maps
  `dev` → `videv.exe.xyz`, signs in through 1Password's SSH agent, and shares
  one connection, so new windows open in ~0.06s.
- **Keys:** two SSH Key items in 1Password's Private vault, each shared by
  every personal machine: `exe.dev` for the dev box and `GitHub` for pushes,
  pulls and commit signing. No private key is on disk: the app's SSH agent
  signs each use after Touch ID (or the app's own unlock on Linux), and only
  while 1Password is unlocked. With the shared connection that is one approval
  per 10 minutes of dev box use, not one per window. Only the public halves are
  on disk, at `~/.ssh/id_ed25519_exe.pub` and `~/.ssh/id_ed25519_github.pub`,
  so ssh asks the agent for that one key and never offers a host any other
  vault key. The agent socket is `~/.1password/agent.sock` on both platforms;
  macOS bootstrap links it there from the app's Group Container. On personal
  Macs, `macos/configs/git/signing.gitconfig` makes git sign commits and tags
  with the GitHub key through 1Password's `op-ssh-sign`, so GitHub shows them
  as Verified; the VM and work machines don't sign. The VM has its own GitHub
  key, registered on GitHub as "ViExeDev".
- **Personal machines only.** The dev box files are declared in
  `config.desktop-personal.toml` (`[dotfile_groups.personal]`): `~/.ssh/config`.
  A work machine doesn't get it; its `~/.ssh/config` stays its own, and it has no
  videv app. Switching a Mac from `personal` to `work` via
  `bash bootstrap.sh work` (or `mise -E macos-work dot apply --prune`) removes
  initd-owned personal links and the app without touching user files.
- **kitty is the dev box terminal.** `kitty/dev-box.sh` runs `ssh dev` in a
  reconnect loop instead of a shell. Hyprland binds it to `SUPER+t`; on a
  personal Mac, `macos/hooks.sh videv-app` creates `~/Applications/videv.app`
  (icon: `macos/configs/videv/`), which starts it in a separate kitty, so `cmd+tab` moves between local and dev
  box windows. A solid pastel blue `REMOTE` label with the host name, in
  tmux's status line, marks the box. It was
  Ghostty until 2026-12-29; [terminals.md](terminals.md) says why. A connection
  dropped across sleep reconnects in place; a clean detach or last-window exit
  closes the window while the box's tmux keeps the session.
  The wait doubles from 1 s to 30 s, because `ssh` also gives up this way when
  you are offline or dismiss 1Password, and a retry every second would keep
  asking. Before each retry the loop turns off mouse tracking and similar modes
  that the dropped tmux left on; otherwise moving the mouse prints junk like
  `^[[<35;40;12M`. `C-c` during the wait closes the window.
- **One tmux:** `dev-box.sh` runs `ssh dev` without starting fish, so the
  laptop's tmux never starts in it. Typing `ssh dev`
  inside the local tmux nests two tmuxes on the same `C-a` prefix instead.
- **The VM itself** is built by `vm/bootstrap.sh`: CLI tools, fish 4, the
  shared configs, the full mise toolchain, gh auth and the GitHub SSH key.

## Set up a new personal Mac (or Linux laptop)

Run these from `~/.config/initd` on the new machine. An agent can do all of
them except registering the key in step 5.

1. `git pull`
2. Run `bash bootstrap.sh personal` (or `bash bootstrap.sh`
   on Fedora). That saves `<platform>-personal` in `miserc.local.toml`, renders
   `vishnukg@gmail.com` into `~/.config/git/local.gitconfig`, and links
   `~/.ssh/config`, plus on macOS `~/.config/git/signing.gitconfig`,
   `~/.1password/agent.sock` and the videv app. Any existing
   `~/.ssh/config` is backed up under `~/.local/state/mise/dotfiles-backups/`.
3. Nothing to do for Colima: the linked SSH config already carries its
   `Include ~/.colima/ssh_config`, so Colima finds it and never writes there.
4. Check any backed-up `~/.ssh/config` for hosts still in use and add them to
   `shared/configs/ssh/.ssh/config`.
5. Sign in to 1Password and turn on **Settings → Developer → Use the SSH
   agent**. Both keys are already registered (exe.dev, and GitHub for
   authentication and signing) and sync down with the vault, so there is
   nothing to generate or register per machine. Bootstrap runs
   `shared/lib/bootstrap.sh ssh-keys`, which copies the public halves out of the agent
   into `~/.ssh/id_ed25519_exe.pub` and `~/.ssh/id_ed25519_github.pub`; if
   the agent was not on yet, re-run it. It does nothing without the personal
   SSH config link. If the machine still has a pre-1Password key
   (`~/.ssh/id_ed25519_exe`, `~/.ssh/id_ed25519`), the script says so: remove
   it from exe.dev or GitHub, then delete the file.
   If the app offers to edit `~/.ssh/config`, decline: that file is this
   repo's, and the `Host *` block it adds would route every SSH login, not
   just exe.dev, through 1Password.
6. Verify: `ssh dev hostname` prints `videv`. The first connection asks to
   trust the host key. exe.dev's SSH proxy answers for `exe.dev` and every
   `*.exe.xyz` VM with the same RSA key, so accept it only if the fingerprint is
   `SHA256:JJOP/lwiBGOMilfONPWZCXUrfK154cnJFXcqlsi6lPo` (recorded 2026-10-16).
   If it differs, stop: the key changed or someone is in the path. Then open
   the dev box: `SUPER+t` on Linux, videv from Spotlight on a Mac.

## Rebuild the VM from scratch

```bash
ssh exe.dev "new --name=videv --disk=100GB --no-email"  # names: 5+ chars, globally unique
ssh dev 'git clone https://github.com/vishnukg/initd ~/.config/initd'
ssh -t dev 'bash ~/.config/initd/bootstrap.sh'        # interactive: gh login, git email, GitHub key
ssh exe.dev restart videv                             # guestd picks up the chsh to fish only on restart
```

Until that restart, logins still come up as `/bin/bash -l`: exe.dev's
`exe-init guestd`, not sshd, spawns the login shell, and it keeps the shell it
read at boot, before bootstrap's `chsh`. Bash never reads the fish config, so
tmux never auto-attaches.

Then remove the old VM's GitHub key ("ViExeDev") from
github.com/settings/keys. The new run registers its own.

## Day to day

- Update the VM: `ssh -t dev 'bash ~/.config/initd/update.sh'`. Security fixes
  also install on their own daily (unattended-upgrades, security pockets only,
  turned back on by bootstrap after exe.dev's image masks it); everything else
  waits for this.
- tmux on the VM is the tmux project's own release build in `~/.local/bin`,
  installed by `vm/hooks.sh tmux` during `vm/bootstrap.sh` and kept current by
  `update.sh`; Ubuntu's 3.4 stays installed as the fallback. A new version only takes over when the
  server restarts: `ssh dev tmux kill-server` ends every session on the box,
  and the kitty window closes; open a new one.
- exe.dev commands: `ssh exe.dev help`, `ssh exe.dev ls`, `ssh exe.dev rm <vm>`.
  Arguments with spaces need the whole command quoted:
  `ssh exe.dev "new --comment='a b'"`
- Plan limits (`ssh exe.dev billing plan`): 4 vCPU / 8 GB RAM / 200 GB disk
  shared across all VMs. A new VM does not get all of it: videv started at
  2 vCPU and was raised with `ssh exe.dev resize videv --cpu=4` (a restart).
  Check a VM's size with `ssh exe.dev resize <vm>`.
- Typing stutter on Linux Wi-Fi, a few seconds at a time: background scanning.
  `90-initd-wifi-bgscan` turns it off on every connection; `iw event -t` shows
  any scan that still runs. Details in [linux-desktop.md](linux-desktop.md).
- Typing stutter on macOS Wi-Fi: `shared/configs/ssh/.ssh/config` already turns
  off keystroke pacing (`ObscureKeystrokeTiming no`) and pins `IPQoS af21`. If
  typing still stutters twice a second, check Wi-Fi before SSH — on 6 GHz,
  macOS's AWDL hops to 5 GHz every ~524 ms (~65 ms blackouts); moving to 5 GHz
  on a channel covering AWDL's social channel (44 or 149) clears the spikes.
