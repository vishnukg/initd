# Machine checkup after the move to mise bootstrap

A task for Claude Code, run once on each machine. On 2026-12-29 all bootstraps
moved to `mise bootstrap`. The code that cleaned up after the old setup was
removed from this repo the same day, before every machine had run it, so a
machine can still carry leftovers. The first Mac did: two Colima login agents
were running side by side.

The user asked for this check and cleanup on every machine below.

| Machine | Env set | Status |
|---|---|---|
| Personal Mac | `macos-personal` | Done 2026-12-29: removed the old `sh.brew.colima` agent, nothing else found |
| Work Mac | `macos-work` | Homebrew program still to remove ([step](#remove-the-homebrew-program)). 2026-12-29: replaced Homebrew's mise with the standalone one, restored the Git email from the old `local.gitconfig` and deleted that file, replaced the `homebrew.mxcl.colima` agent with `dev.mise.colima` |
| Fedora laptop | `linux-personal` | Not checked |
| Ubuntu VM | `vm-personal` | Not checked |

## Rules

- Run every check first and tell the user what you found. The checks change
  nothing.
- Then apply the fixes given here. Ask before anything that isn't listed, and
  before stopping something that is in use (see the Colima step).
- Look at a file before deleting it. If it holds anything these steps don't
  describe, ask.
- `sudo` and `gh auth` prompts need the user: ask them to run that command as
  `! <command>`.
- This repo is public. Never commit an email address, a hostname or a file from
  the machine.

## 1. Every machine

```bash
cd ~/.config/initd && git status --short && git pull --ff-only
cat shared/configs/mise/.config/mise/miserc.local.toml   # the machine's env set
command -v mise                                          # expect ~/.local/bin/mise
ls shared/configs/git/local.gitconfig                    # expect: no such file
git config user.email                                    # expect the right address for this machine
mise dot status | head -1                                # expect every entry up to date
mise bootstrap plan | tail -1                            # expect 0 create, 0 update

# Links into this repo whose target is gone. Expect no output.
find ~ -maxdepth 1 -type l -lname '*initd*' ! -exec test -e {} \; -print
find ~/.config ~/.local/bin ~/.local/share ~/.ssh ~/.colima ~/.icons ~/.claude -maxdepth 5 \
  -path '*/initd-backups' -prune -o -type l -lname '*initd*' ! -exec test -e {} \; -print 2>/dev/null
```

- **`shared/configs/git/local.gitconfig` exists.** It held the Git email before
  mise did. Nothing reads it now, and it is no longer in `.gitignore`, so
  `git add -A` would publish the address. If `git config user.email` is empty or
  wrong, run `mise vars git_email=<address from the file>` and `mise dot apply`,
  check again, then delete the file.
- **`mise` is `/opt/homebrew/bin/mise`.** Homebrew's build cannot update itself,
  so `update.sh` fails. Install the standalone one with
  `curl -fsSL https://mise.run | sh`, check that `~/.local/bin/mise` comes first,
  then ask before removing Homebrew's.
- **A dangling link.** Check with `git log --all -- <old path>` that the target
  was removed from this repo, then delete the link.
- **The plan wants to create or update something.** Finish the steps below, then
  see [Finish](#4-finish).

## 2. macOS

```bash
launchctl list | grep -i colima                 # expect only dev.mise.colima
ls ~/Library/LaunchAgents | grep -i colima      # expect only dev.mise.colima.plist
docker ps                                       # what a restart would interrupt
```

If `sh.brew.colima` or `homebrew.mxcl.colima` is there, both agents run
`colima start -f` at login and compete for the VM. The fix restarts the VM, so if
`docker ps` lists running containers, ask first. Images and stopped containers
survive.

```bash
label=sh.brew.colima                            # or homebrew.mxcl.colima
cat ~/Library/LaunchAgents/$label.plist         # expect Homebrew's stock plist: colima start -f
launchctl bootout gui/$(id -u)/$label
rm ~/Library/LaunchAgents/$label.plist
launchctl kickstart -k gui/$(id -u)/dev.mise.colima
until docker info >/dev/null 2>&1; do sleep 1; done; docker ps -a
```

If `dev.mise.colima` isn't loaded at all, run
`mise bootstrap macos launchd-agents apply` instead of the `kickstart`.

### Remove the Homebrew program

The user wants every Mac set up like the personal one: no `brew`, with mise
managing what is in `/opt/homebrew`. **Keep the packages**: fish (the login
shell), git, tmux and the apps live there. Never run Homebrew's uninstall script,
which deletes them too.

```bash
command -v brew                                 # expect nothing
mise bootstrap packages status --json | grep managed_by   # expect only "mise"
```

If either differs, do this in order. It was written from mise's docs and the
personal Mac's end state, not tried on a Mac that still had `brew`, so stop and
tell the user if a step behaves differently.

1. **Look first.** Show the user `brew services list`, `brew tap`,
   `brew leaves` and `brew list --cask`. Ask about any service, third-party tap
   or package that `config.macos.toml` doesn't cover. Look for `brew` in
   `~/.zprofile`, `~/.bash_profile` and `local*.fish`: those lines would fail.
2. **Hand the casks to mise.** mise never upgrades a cask Homebrew installed, so
   without `brew` some would never update. With Homebrew's record out of the way,
   `adopt = true` takes over the app in place, but only if it is identical to
   the current release. Start with `iterm2`, then do the other apps one at a time:

   ```bash
   cask=iterm2
   brew upgrade --cask --greedy "$cask"          # can restart or replace the app
   mkdir -p ~/homebrew-backup/Caskroom
   mv "/opt/homebrew/Caskroom/$cask" ~/homebrew-backup/Caskroom/
   mise bootstrap packages apply "brew-cask:$cask"
   ```

   If `apply` fails, move the record back and tell the user. Ask before
   upgrading the terminal this session runs in. For the `font-*` casks, run
   `brew uninstall --cask <font>` and then the same `apply`. For
   `google-chrome`, which the work profile skips, only move the record: the app
   stays and updates itself.
3. **Check** that `managed_by` now shows only `"mise"`. Don't go on until it does.
4. **Move Homebrew's own files aside.** `/opt/homebrew` is Homebrew's Git
   checkout, so Git knows which files are its own. Show the user the list, which
   must not contain `Cellar`, `Caskroom`, `opt`, `etc`, `var`, `lib` or `share`,
   and ask before moving anything:

   ```bash
   git -C /opt/homebrew ls-tree --name-only HEAD | grep -vx bin   # the list
   git -C /opt/homebrew ls-tree --name-only HEAD bin/             # expect only bin/brew
   ```

   Move each listed entry, then `bin/brew`, then `.git` last, into
   `~/homebrew-backup/`. Delete only the links this leaves dangling, such as
   `brew`'s completions and man page:
   `find /opt/homebrew/{bin,share,etc} -type l ! -exec test -e {} \; -print`.
5. **Prove it.** In a new terminal: `fish`, `git`, `gh`, `tmux` and `docker ps`
   work, and `sup` finishes. The user can delete `~/homebrew-backup` after that.

## 3. Linux

### Fedora laptop

```bash
dnf copr list | grep paolino                    # expect nothing
ls -ld ~/.local/share/wallpapers                # expect a directory, not a link
gsettings get org.blueman.general plugin-list   # expect !StatusIcon, !ShowConnected, !StatusNotifierItem
ls -d ~/.local/share/fonts/{FiraCode,SymbolsNerdFont} ~/.local/share/icons/MoreWaita
firewall-cmd --list-ports                       # expect 6001-6129/udp
systemctl --failed; systemctl --user --failed   # expect none
find /etc -name '*initd*' 2>/dev/null           # each one should be in config.linux.toml
ls ~/.config/systemd/user                       # initd's units should be in config.linux.toml
```

- **The `paolino/hyprmoncfg` COPR is still enabled.** hyprmoncfg now comes from
  its upstream release: `sudo dnf -y copr remove paolino/hyprmoncfg`.
- **`~/.local/share/wallpapers` is a link** to the old `shared/wallpaper`: delete
  the link. The next bootstrap clones the wallpapers repo there.
- **blueman's tray plugins aren't all off, or a font or icon folder is missing.**
  Run `linux/hooks.sh post-dotfiles` in the desktop session. Before 2026-12-29
  the blueman step could wrongly report its settings as unavailable.
- **An `/etc` file or user unit that no config mentions.** Show it to the user
  and ask.

[The desktop doc](linux-desktop.md#checking-a-live-laptop) has the checks for the
running compositor and the system tuning.

### Ubuntu VM

```bash
ls /etc/apt/sources.list.d /etc/apt/keyrings
gh auth status 2>&1 | grep -i scopes            # expect no admin:public_key
command -v tmux                                 # expect ~/.local/bin/tmux
systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
```

- **`github-cli.list`, `githubcli-archive-keyring.gpg` or
  `fish-shell-ubuntu-release-4-*` is there** beside mise's own sources: apt then
  fails on conflicting `Signed-By`. `vm/hooks.sh pre-packages` still removes
  them, and every bootstrap runs it.
- **The GitHub token still has `admin:public_key`.** Before 2026-12-29 the step
  that drops it could miss it. The user runs
  `gh auth refresh -h github.com -r admin:public_key`.
- **A timer is masked or disabled:** the next bootstrap turns it back on.

## 4. Finish

1. Apply the current configuration. This also upgrades OS packages and tools and
   can ask for a password, so have the user run it: `! sup`, or
   `! bash ~/.config/initd/update.sh` in bash.
2. Repeat the checks above, then run `./test.sh` (`./test.sh vm` on the VM).
3. Update the machine's row in the table: the date and what you found, in general
   terms. Commit to `main` and push; this repo doesn't use branches. If this
   machine can't push, give the user the line to add from another one.

When every row says Done, remove the migration code that is left, with its tests:

- `retire_legacy_apt_sources` in `vm/hooks.sh`
- the check for an older mise in `ensure_mise_local` (`shared/lib/bootstrap.sh`)
- this file, and its mentions in `CLAUDE.md` and `README.md`
