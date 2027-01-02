# kitty

On a personal Mac, kitty opens the Lima development VM. It opens local shells on work Macs and Linux. It also opens the dev box on
Linux (`SUPER+t`). On a personal Mac the dev box opens in
[Ghostty](#ghostty-on-the-mac) ([remote-dev-box.md](remote-dev-box.md)). kitty has no split or tab shortcuts: tmux
does that, and its panes survive the terminal closing.

## Files

| File | What it holds |
|---|---|
| `shared/configs/kitty/.config/kitty/kitty.conf` | Everything the platforms share |
| `…/kitty/macos.conf`, `…/kitty/linux.conf` | What differs, pulled in by `include ${KITTY_OS}.conf` |
| `…/kitty/start-tmux.sh` | Starts local tmux |
| `shared/configs/ssh/.ssh/dev-box.sh` | The `ssh dev` loop |

The include stays on the last line, because a later value wins.

Put a Linux-only value in a config file, never in a launch flag. A flag reaches
only the windows opened by that one shortcut, not rofi or `.desktop` launches.

kitty does not pick up edits by itself: press `Ctrl+Shift+F5` in each open
window. Its own watcher (`auto_reload_config`) is off because it keeps a 16 MB
helper process running for every kitty.

## Personal Mac

The personal mise profile links `~/.config/initd-lima.conf`. The first launch creates
a VM if missing. New instances use Ubuntu 24.04 Minimal on Apple Silicon.
Run `bash ~/.config/initd/macos/lima.sh setup dev` from a Mac terminal to retry setup.
A guest clone of the public initd repository gets the bootstrap files from this checkout
on first setup. Only the files listed in `macos/lima.sh` are sent.

| Shortcut | Destination |
|---|---|
| Cmd+N, Cmd+Enter or Cmd+Shift+N | Development VM |
| Cmd+M | Native Mac tmux |
| Cmd+Shift+M | Minimize the current window |
| Cmd+Shift+P | Pick dev or sandbox |

New sessions start in `~/Dev` inside the selected VM. Reattaching preserves the
existing session. Use Cmd+M for Mac administration and Ghostty for exe.dev.

Inside the VM use Ctrl+A then S for sessions or Ctrl+A then G for agents.
Clone projects inside the guest and sign in to each agent there. Run Docker
and Compose directly in the guest. Mac Colima can stay stopped.

While `dev` runs, Lima reserves TCP ports 3000, 4200, 5001, 5173, 8000 and
8080 on the Mac's 127.0.0.1 and forwards each to the same guest port.
Start a server on guest port 5001 and open `http://localhost:5001` on the Mac.
Port 5000 stays free for AirPlay. For Docker, publish the container port to
one of these guest ports. The sandbox has no forwarded ports.

Keep the native agent sandbox enabled. Projects in a VM share access to its
files and credentials. Neither VM has host mounts or a forwarded SSH agent.
Lima blocks host loopback access. Guest internet and LAN access remain available.
Only run reviewed changes on the Mac, especially changes to initd itself.

`dev` starts when you log in to the Mac. `sandbox` starts when you pick it. Both run
under launchd (`dev.mise.lima-dev`, `dev.mise.lima-sandbox`), because macOS kills
everything kitty started when kitty quits. So quitting kitty leaves guest jobs running.
A VM started by hand with `limactl start` belongs to that terminal app instead.

To save battery after jobs finish, use `limactl stop dev` or `limactl stop sandbox`.
Stopping ends guest processes, including tmux sessions. Files persist. The VM stays
stopped until you open it from kitty, or for `dev`, log in again.
If a VM does not start, see `~/Library/Logs/lima-dev.log` and `~/.lima/dev/ha.stderr.log`.

The sandbox persists until explicitly deleted. For a clean sandbox after untrusted
work, save anything needed, stop it, then run `limactl delete sandbox` on the Mac.
Selecting it again creates a fresh guest.

## Starting local tmux

`start-tmux.sh` opens tmux directly instead of loading fish just to start it. It
takes over a session no window is showing, or makes a new one. It falls back to
fish when tmux is missing or fails, or when `INITD_TMUX_AUTO_ATTACH=0` is set in
the environment or in `~/.config/fish/local.env.fish`. `config.fish` does the
same for other terminals.

## Fonts

Berkeley Mono 16 with ligatures. It is a paid font from the private
`vishnukg/fonts` repo, fetched by `shared/lib/bootstrap.sh fonts`. Without it, kitty
falls back to the platform's default.

- **kitty needs exact names** (`postscript_name=`). In the italic files the
  basic name fields say "Berkeley Mono Oblique" / "Regular", and only the newer
  fields group them with the rest. macOS reads the basic ones, so asking for the
  family's italic finds nothing there. The names differ from the file names:
  `BoldOblique`, not `Bold-Oblique`.
- **Linux needs `linux/configs/fontconfig/fonts.conf`.** Every face except
  Regular has a few glyphs of uneven width, so fontconfig decides they are not
  monospaced and kitty never sees them. Without that rule, bold and italic
  silently turn into FiraCode.
- **Icons** come from Symbols Nerd Font: a cask on macOS,
  `install_nerd_font` in `linux/hooks.sh` on Linux. If icons change
  width, that font has gone missing.
- **kitty rejects patched Nerd Fonts on macOS** and silently uses Menlo. If it
  ever moves to one, address the faces by `postscript_name` again: matching
  Fira Code by family and style picks Light for everything.

Check what is used with `kitty --debug-font-fallback`, and italics by eye:
`printf '\e[3mitalic \e[1mbold italic\e[0m\n'`.

## Opacity and blur

Opaque black (`#000000`) on both platforms.

- On Linux, `terminal-opaque` and `no-blur-apps` keep Hyprland from running
  full-screen FP16 blur passes behind every terminal frame on the integrated
  GPU.
- On macOS, a blurred window shows up flat grey (`#353535`) in a screen share
  because the capture has nothing behind the window.

## Typing speed

- `repaint_delay 6` in kitty: the default of 10 ms is longer than one 120 Hz
  frame (8.3 ms), so kitty missed every second frame and ran at 60 fps.
- `wayland_enable_ime no`: kitty's docs say its input-method support adds delay,
  and nothing here uses one.
- `sync_to_monitor` and `input_delay` stay at their defaults. Hyprland drops
  unsynced frames anyway, and a lower input delay can make tmux and Neovim
  flicker.
- `cursor_trail 3` only shows on jumps of more than two cells. The dev box echoes
  each key about 20 ms later, and a trail on every key makes typing look late.

## Ghostty on the Mac

Ghostty is back since 2026-12-31, on personal Macs only, and only for the dev
box: every window runs `~/.ssh/dev-box.sh`. Config: `macos/configs/ghostty/config`.

- **Same SSH path as kitty**: same script, same `~/.ssh/config`, same shared
  connection. Any difference in feel is the terminal's own drawing.
- **Typing lag here is the network, not the terminal** (measured 2026-12-31 with no
  terminal involved): about 21 ms per key, with Wi-Fi spikes of 90 ms and more;
  tmux and fish add about 2 ms. kitty and iTerm2 on the box lagged the same.
  Compare only windows that show the cloud label: a local one has no delay.
- **tmux needs its `xterm-ghostty` line** in `terminal-features`, on the box too.
  Without `sync`, redraws arrive in pieces.
- **Cursor trail** (`shaders/cursor-trail.glsl`) fades over 55 ms on line changes
  and horizontal jumps over two cells. It leaves the destination cell untouched.
  The old 120 ms trail felt late over SSH. Remove the `custom-shader` line to
  disable the trail and the extra redraws while the window is focused.
- `font-thicken` and the two `adjust-cell-*` settings match kitty's weight and
  cell size on a Retina screen (20x39 pixels; Ghostty alone rounds to 19x38).
- **`window-vsync = false`**: both were tried on 2026-12-31, and with it on typing
  visibly stuttered more. Off can tear, and Ghostty's docs warn of kernel panics
  (last reported on macOS 14) and trouble with DisplayLink monitors, so remove it
  first if the Mac crashes. Only new windows pick up a change.

It was the dev box terminal on both platforms until 2026-12-29. On the Linux
laptop it stays removed:

- **Typing felt sticky** next to kitty on the same connection. A 2024
  [camera test](https://github.com/vizenc/terminal-benchmark) on Hyprland had
  Ghostty at 38 ms from key press to screen and kitty at 18 ms.
- **It leaked memory.** A shared process went from 81 MB to 261 MB over 10 windows
  and kept it after they closed (1.4.0; upstream #9433, #9786, #10269). kitty gave
  all of it back on the same load.
- **It started slowly.** 0.68 s for a cold window, against 0.22 s for kitty.
