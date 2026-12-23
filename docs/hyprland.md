# The Hyprland config

`linux/configs/hypr/hyprland.lua` holds the settings. This file holds the
reasons that would otherwise be long comments in it. Monitors, sleep and the
lock screen's recovery are in [linux-monitors.md](linux-monitors.md); kitty and
Ghostty are in [terminals.md](terminals.md).

## Changing it

- **A setting equal to Hyprland's default is left out.** `hyprctl descriptions`
  lists every option with its default and current value.
- **Check an edit** with `Hyprland --verify-config --config <path>`, then run
  `hyprctl reload`. The automatic reload can miss a file that a tool replaced
  instead of writing in place, as git and `sed -i` do.
- **`.lua` or `.conf` is chosen at startup**, never on a reload.
- **The last line belongs to hyprmoncfg.** Keep it verbatim and last.
- **A command must not start with `[`.** Hyprland runs commands through
  `/bin/sh -c`, so none needs its own `sh -c`, but it reads a leading `[…]` as
  window rules and drops it. Write `test` instead.

The keys began as a port of this repo's old i3 config, which is why `$mod+w`
and `$mod+s` both toggle a group: i3 had separate tabbed and stacked layouts.

## Starting the session

XDG autostart never fires here, because `xdg-desktop-autostart.target` is
started by a session manager and Hyprland does not have one.

**The environment import.** Hyprland 0.57 already exports `WAYLAND_DISPLAY`,
`DISPLAY`, `HYPRLAND_INSTANCE_SIGNATURE`, `XDG_CURRENT_DESKTOP`,
`QT_QPA_PLATFORMTHEME`, `PATH` and `XDG_DATA_DIRS`. `session_vars` adds the
rest and repeats some, so it does not matter which runs first. The one that
bites is `XDG_SESSION_TYPE`: without it, apps launched from the bar took
themselves for a non-Wayland session and Brave picked XWayland.

**`initd-hyprland-session.service`** reaches `graphical-session.target`.
Hyprland tries to do this itself, but the package puts its target where systemd
does not look; linux-monitors.md lists when the shim can go. If the unit is
still active, the last session crashed before stopping it, so hyprmoncfgd and
the bar are restarted to pick up the new environment.

**1Password** costs several hundred MB, and is started because it is the SSH
agent for GitHub and the dev box: without it `git push` and `ssh dev` fail.

**mate-polkit** is the password prompt because it is GTK3 and follows the dark
theme. lxpolkit was GTK2 and drew in the old default look.

## Alt+Tab has no "release Alt to choose"

The switch happens on the press. Hyprland suppresses a bare Alt release bind
once Alt+Tab has fired (`suppressSubChords` in `src/keybinds/Manager.cpp`). A
release bind inside a submap never matches either, since a release is looked up
in the submap that was active when the key went down.

## Drawing less

The GPU is integrated and shares system memory, so the config avoids work that
does not show.

- **Windows are opaque and never blurred** (since 2026-11-09). At 0.96 opacity,
  Hyprland blurred and composited the whole frame behind every window. Only the
  bar, its panels and rofi blur now.
- **Blur is two passes with `xray` and no noise.** Three looked the same, and
  dropping the noise shader avoids extra per-pixel GPU work. `xray` blurs the
  cached wallpaper instead of the live windows underneath.
- **Tiled windows have no shadow**, since it would barely show.
- **Window borders are soft pastel blue** (matching the active workspace pill
  and accent across the shell) with no animation so nothing repaints at rest.
- **Left at their defaults on purpose:** `decoration.blur.popups` (app menus
  would pull in a blur pass), `decoration.motion_blur` (an extra sample on the
  busiest frames), `misc.animate_manual_resizes` and
  `misc.animate_mouse_windowdragging` (animating drags/resizes adds input lag),
  and `decoration.dim_inactive` and the opacities (the border is the focus cue).
- **`render.use_fp16` stays on auto.** The panel's `cm = "edid"` makes auto pick
  16-bit buffers. Forcing 8-bit on 2026-12-22 saved 48 MB of GPU memory, but GPU
  load, CPU and battery draw measured the same, and it would also hold back a
  future HDR or 10-bit monitor.

## Text, Qt and the cursor

- **Stem darkening** is FreeType's macOS-style thickening of small text, off by
  default. `hintslight` sends TrueType fonts such as Inter through the
  autofitter, so both halves of `FREETYPE_PROPERTIES` are needed. It adds about
  3% more ink at 1.33x and is read when each app starts.
- **Qt uses its own gtk3 platform theme**, so Qt apps follow any GTK theme
  change. Kvantum does not, which is why it is not used.
- **The cursor is set twice.** `XCURSOR_SIZE` is what Hyprland draws and
  `linux/setup.sh` sets the same size for GTK apps.
