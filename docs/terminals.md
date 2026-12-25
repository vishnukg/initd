# kitty and Ghostty

kitty is the local terminal on both platforms. On personal machines Ghostty is
the dev box terminal: every window runs `ssh dev`
([remote-dev-box.md](remote-dev-box.md)). Elsewhere it is a spare local
terminal, on `SUPER+t` under Hyprland.

The two look the same, so a font or colour change goes in both. Neither has
split or tab shortcuts. tmux does that, and its panes survive the terminal
closing.

## Files

| File | What it holds |
|---|---|
| `shared/configs/kitty/.config/kitty/kitty.conf` | Everything the platforms share |
| `…/kitty/macos.conf`, `…/kitty/linux.conf` | What differs, pulled in by `include ${KITTY_OS}.conf` |
| `…/kitty/start-tmux.sh` | What each kitty window runs |
| `shared/configs/ghostty/.config/ghostty/config` | Ghostty, both platforms |
| `linux/configs/ghostty/linux.conf` | Linux-only Ghostty settings |
| `shared/configs/ghostty/dev-box.conf` | The `ssh dev` loop, linked on personal machines only |

The includes stay on the last lines, because a later value wins. Ghostty cannot
choose a file by platform, so `linux/setup.sh` links `linux.conf` next to the
shared config and `config-file = ?linux.conf` skips it when it is missing.
Options for the other platform (`macos_*`, `gtk-*`) are ignored, so those can
sit in the shared files.

Put a Linux-only value in a config file, never in a launch flag. A flag reaches
only the windows opened by that one shortcut, not rofi or `.desktop` launches.

kitty does not pick up edits by itself: press `Ctrl+Shift+F5` in each open
window. Its own watcher (`auto_reload_config`) is off because it keeps a 16 MB
helper process running for every kitty.

## Starting tmux

`start-tmux.sh` opens tmux directly instead of loading fish just to start it. It
takes over a session no window is showing, or makes a new one. It falls back to
fish when tmux is missing or fails, or when `INITD_TMUX_AUTO_ATTACH=0` is set in
the environment or in `~/.config/fish/local.env.fish`. `config.fish` does the
same for other terminals.

## Fonts

Both run Berkeley Mono 16 with ligatures. It is a paid font from the private
`vishnukg/fonts` repo, fetched by `shared/lib/fonts.sh`. Without it, both fall
back to the platform's default.

- **kitty needs exact names** (`postscript_name=`). In the italic files the
  basic name fields say "Berkeley Mono Oblique" / "Regular", and only the newer
  fields group them with the rest. macOS reads the basic ones, so asking for the
  family's italic finds nothing there. The names differ from the file names:
  `BoldOblique`, not `Bold-Oblique`.
- **Ghostty uses plain style names**, since it lists all four faces under one
  family.
- **Linux needs `linux/configs/fontconfig/fonts.conf`.** Every face except
  Regular has a few glyphs of uneven width, so fontconfig decides they are not
  monospaced and kitty never sees them. Without that rule, bold and italic
  silently turn into FiraCode.
- **Icons** come from Symbols Nerd Font: a cask on macOS,
  `install_symbols_nerd_font` in `linux/setup.sh` on Linux. If icons change
  width, that font has gone missing.
- **kitty rejects patched Nerd Fonts on macOS** and silently uses Menlo. If it
  ever moves to one, address the faces by `postscript_name` again: matching
  Fira Code by family and style picks Light for everything.

Check what is used with `kitty --debug-font-fallback`, or
`ghostty +show-face --string=Ag`. Ghostty prints only the family, so check
italics by eye: `printf '\e[3mitalic \e[1mbold italic\e[0m\n'`.

`font-thicken` and the two `adjust-cell-*` settings make Ghostty match kitty on
a Retina Mac, where kitty rounds its cell up and Ghostty rounds to the nearest
pixel (20x39 against 19x38). At 1.33x on the Linux laptop the heights already
match and the extra pixel spaced letters out, so `linux.conf` resets the width.

## Opacity and blur

Both are opaque on both platforms.

- On Linux, both terminals set `#0c0f17` obsidian background in their
  `linux.conf` files (`shared/configs/kitty/.config/kitty/linux.conf` and
  `linux/configs/ghostty/linux.conf`) so they match Quickshell and GTK4 while
  `terminal-opaque` and `no-blur-apps` keep Hyprland from running full-screen
  FP16 blur passes behind every terminal frame on the integrated GPU.
- On macOS, both remain opaque: a blurred window shows up flat grey (`#353535`)
  in a screen share because the capture has nothing behind the window.

## Typing speed

- `repaint_delay 6` in kitty: the default of 10 ms is longer than one 120 Hz
  frame (8.3 ms), so kitty missed every second frame and ran at 60 fps.
- `wayland_enable_ime no`: kitty's docs say its input-method support adds delay,
  and nothing here uses one.
- `sync_to_monitor` and `input_delay` stay at their defaults. Hyprland drops
  unsynced frames anyway, and a lower input delay can make tmux and Neovim
  flicker.
- Ghostty has no cursor trail. The dev box echoes each key about 19 ms later,
  and animating on top of that made the cursor visibly late. On the Linux laptop
  the shader also kept the GPU busy. kitty has a trail (`cursor_trail 3`), for
  jumps of more than two cells.

## One process per window

Neither terminal shares one process between windows, because Ghostty leaks
memory each time a window closes and only gives it back on exit.

| Ghostty, one shared process | Before | After | With no windows open |
|---|---|---|---|
| 1.3.1, about 5 windows opened and closed | 69 MB | 204 MB | 204 MB |
| 1.4.0, 10 windows | 81 MB | 261 MB | 260 MB |

One reached 1,068 MB after a day. Upstream issues: #9433, #9786, #10269. kitty
peaked at 162 MB on the same load and returned all of it.

That is also why there is no Ghostty server and why kitty became the default. A
new kitty window takes about 0.22 s. Ghostty takes 0.68 s cold, or 0.62 s
through a server. Nothing tried made its cold start faster: renderer, font,
accessibility and shell integration all measured 640–690 ms.

- Fedora's desktop entry starts Ghostty with `--gtk-single-instance=true`, which
  beats the config file, and D-Bus activation ignores the command line entirely.
  `linux/scripts/ghostty-launcher.mjs` replaces that entry with one that has
  neither.
- A shared instance also drops flags passed by later launches.
