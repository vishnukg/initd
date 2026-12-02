-- Hyprland config — originally a direct port of this repo's old i3 config
-- (linux/configs/i3/, removed with the rest of the X11 stack; git history has
-- it), then ported from hyprlang (hyprland.conf) to Lua ahead of hyprlang's
-- removal in Hyprland 0.57. The core keybindings (focus, move, workspaces,
-- splits, resize mode) still follow that i3 config, with comments where a
-- concept has no exact Hyprland equivalent; the rest (Ghostty, the Copilot
-- key, Ctrl+Super+Q lock, bar toggle) were added since. Hyprland picks
-- .lua vs .conf at STARTUP only, never on `hyprctl reload` — validate edits
-- with `Hyprland --verify-config --config <path>` instead of restarting.
-- Reference: https://wiki.hypr.land/Configuring/

local mod = "SUPER"

-- GDM does not start fish, so its PATH has no mise shims. Session helpers
-- written in Node must resolve just as they do from an interactive shell.
local home = os.getenv("HOME")
hl.env("PATH", home .. "/.local/share/mise/shims:" .. home .. "/.local/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin"))

-- Breeze (KDE's cursor; breeze-cursor-theme in packages.txt) when installed,
-- otherwise Adwaita, which every Fedora has -- a missing package must never
-- leave the session with no cursor. linux/setup.sh makes the same choice for
-- GTK's gsetting, and ~/.icons/default inherits Breeze then Adwaita.
local cursor_theme = "Adwaita"
do
    local probe = io.open("/usr/share/icons/breeze_cursors/index.theme", "r")
    if probe then
        probe:close()
        cursor_theme = "breeze_cursors"
    end
end
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", cursor_theme)

-- Qt apps (EasyEffects, Media Writer) follow the GTK theme the way Omarchy 4
-- does it: Qt's own gtk3 platform theme (libqgtk3.so, shipped in
-- qt6-qtbase-gui) hands Fusion the GTK palette, so Qt windows go dark with
-- everything else and track any later GTK theme change. No Kvantum and no
-- QT_STYLE_OVERRIDE: Omarchy dropped both, since Kvantum never followed the
-- GTK theme. Wayland first, XWayland as the fallback.
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "gtk3")

-- No accessibility bus: every GTK app otherwise starts at-spi-bus-launcher and
-- at-spi2-registryd (~15 MB, two processes) and pays the bridge setup at
-- launch. Nothing here uses a screen reader; drop these two lines if one is
-- ever needed. GTK4 reads GTK_A11Y, GTK3/ATK reads NO_AT_BRIDGE. Exported to
-- D-Bus/systemd activation too (session_vars), so the portals and anything
-- else activated that way skip it as well.
hl.env("GTK_A11Y", "none")
hl.env("NO_AT_BRIDGE", "1")

-- FreeType stem darkening, the macOS-style thickening of glyph strokes at
-- small sizes. FreeType ships it off, so light-on-dark UI text (GTK, Firefox,
-- rofi, the bar) renders thinner than the same font on a Mac. cff: covers OTF
-- faces (Berkeley Mono); autofitter: covers TrueType faces such as Inter,
-- because hintslight routes them through the autofitter. Measured with
-- pango-view at this monitor's 1.33x: about 3% more ink, no change in glyph
-- shape. Read when each app starts; exported in session_vars below so apps
-- started by D-Bus and systemd get it too. Takes effect from the next login.
hl.env("FREETYPE_PROPERTIES", "cff:no-stem-darkening=0 autofitter:no-stem-darkening=0")

-- ── Monitors ──────────────────────────────────────────────────────────────────
-- Wayland replaces the whole autorandr/xsettingsd/Xft.dpi machinery with
-- per-monitor scale. 1.33333 on the laptop panel (2560x1600, ~224 PPI) — a
-- 1920x1200 logical workspace; adjust per monitor if needed. This was 1.5
-- (tuned for the old machine's panel), then 1.25, which read a touch small.
-- cm = "edid": the panel is DCI-P3 (EDID primaries, ~1.38x sRGB), so the
-- default "srgb" preset sends sRGB values unconverted and every colour comes out
-- oversaturated; "edid" maps sRGB into the panel's real gamut.
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = "1.33333", cm = "edid" })
hl.monitor({ output = "",      mode = "preferred", position = "auto", scale = "1.33333" })
-- The external monitors at the mode and scale their saved hyprmoncfg profiles
-- use (keep these in step with linux/configs/hyprmoncfg/profiles/). The
-- generated file loaded at the end names only the outputs of the profile
-- applied last, so a monitor hotplugged after the `laptop` profile used to
-- come up through the catch-all above at its preferred 60 Hz and then be
-- switched to its real mode a few seconds later, once hyprmoncfgd caught up.
-- Waking a closed laptop by plugging the Dell in did exactly that while the
-- session was locked, and hyprlock 0.9.7 lost its lock surface on the mode
-- change: a black, still-locked monitor (no upstream issue for that exact
-- symptom; hyprwm/hyprlock#779 is the nearest open report). With these the monitor arrives in its final mode, and the profile
-- switch that follows only moves it and turns the panel off. Position is left
-- to the profile.
hl.monitor({ output = "desc:Dell Inc. DELL U2725QE 3VSH584", mode = "3840x2160@60",  position = "auto", scale = "1.33333" })
hl.monitor({ output = "desc:BNQ BenQ RD320U V9R01600019",    mode = "3840x2160@60",  position = "auto", scale = "1.06667" })

-- ── Input ─────────────────────────────────────────────────────────────────────
hl.config({
    input = {
        -- setxkbmap -option ctrl:nocaps
        kb_options = "ctrl:nocaps",
        -- Start repeating after 350 ms, at 30 repeats per second.
        repeat_delay = 350,
        repeat_rate = 30,

        follow_mouse = 1,
        touchpad = {
            natural_scroll = true,
            tap_to_click = true,
        },
    },
    -- The cursor hides while typing or after 5 s idle and comes back on movement.
    cursor = {
        hide_on_key_press = true,
        inactive_timeout = 5,
    },

    -- Effortless 3-finger touchpad workspace swipes: shorter throw and faster
    -- flick commit so switching feels like macOS Spaces.
    gestures = {
        workspace_swipe_distance = 260,
        workspace_swipe_cancel_ratio = 0.25,
        workspace_swipe_min_speed_to_force = 15,
        workspace_swipe_create_new = true,
    },
})

-- Three fingers left or right switch workspace, the same motion as the
-- workspaces animation below (slidefade), so the swipe and the switch read as
-- one movement.
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

-- ── Autostart ─────────────────────────────────────────────────────────────────
-- Everything below is started explicitly because XDG autostart never fires
-- here: initd-hyprland-session.service does bring up graphical-session.target,
-- but xdg-desktop-autostart.target is started by the session manager (GNOME
-- does, Hyprland doesn't), so nm-applet's, blueman's and 1Password's
-- /etc/xdg/autostart entries would otherwise be skipped.
local session_vars = "WAYLAND_DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORM QT_QPA_PLATFORMTHEME XCURSOR_THEME XCURSOR_SIZE GTK_A11Y NO_AT_BRIDGE FREETYPE_PROPERTIES"
hl.on("hyprland.start", function()
    -- Make portals (screenshare, file pickers) and D-Bus- or systemd-started
    -- apps see the session environment (the QT_QPA_* pair included, so a
    -- Qt app started that way still follows the GTK theme), then reach
    -- graphical-session.target and (re)start hyprmoncfgd and Quickshell under
    -- it. Quickshell (the bar) is a unit so a crash restarts it in a second
    -- (initd-quickshell.service); restarted rather than just started so a
    -- second login never keeps a bar holding the previous session's env.
    --
    -- Hyprland 0.57 does most of this itself: it imports WAYLAND_DISPLAY,
    -- DISPLAY, HYPRLAND_INSTANCE_SIGNATURE, XDG_CURRENT_DESKTOP,
    -- QT_QPA_PLATFORMTHEME, PATH and XDG_DATA_DIRS into systemd and D-Bus,
    -- and runs `systemctl --user start hyprland-session.target`, which binds
    -- graphical-session.target (the wiki now says to drop manual systemctl
    -- calls). That start fails silently here because the sdegler COPR
    -- installs the target under /usr/lib64/systemd/user/, which is not on
    -- the user manager's unit path (`systemd-analyze --user unit-paths`), so
    -- initd-hyprland-session.service stays the thing that reaches the
    -- target, and the import below carries the variables Hyprland does not
    -- export (the full list is kept: re-importing the others is harmless,
    -- and it does not depend on which runs first). XDG_SESSION_TYPE is one:
    -- GDM sets it on Hyprland, but without it in systemd's environment every
    -- app the bar launches (initd-quickshell.service) took itself for a
    -- non-Wayland session, and Chromium/Brave then picked XWayland. Once the
    -- package puts the target where systemd looks, the service and the
    -- start line can go.
    -- dbus-update-activation-environment --systemd updates both D-Bus and the
    -- systemd user manager in one call. On a clean login, graphical-session
    -- (and its PartOf= services) were stopped on the previous exit, so starting
    -- initd-hyprland-session.service starts hyprmoncfgd and Quickshell once
    -- with the fresh env. Only if the unit is still active (e.g. after a crash
    -- that skipped Hyprland's shutdown stop) do we restart them explicitly.
    hl.exec_cmd("sh -c '"
        .. "dbus-update-activation-environment --systemd " .. session_vars
        .. " && if systemctl --user is-active --quiet initd-hyprland-session.service; then"
        .. " systemctl --user restart hyprmoncfgd.service initd-quickshell.service;"
        .. " else"
        .. " systemctl --user start initd-hyprland-session.service;"
        .. " fi'")

    -- Polkit auth agent (GNOME ships its own inside gnome-shell; Hyprland needs
    -- one): the password prompt for pkexec, 1Password's system unlock and the
    -- like. mate-polkit is GTK3, so it gets adw-gtk3-dark; lxpolkit was GTK2
    -- and drew in the old default look. Its XDG autostart entry is MATE-only.
    hl.exec_cmd("/usr/libexec/polkit-mate-authentication-agent-1")

    hl.exec_cmd("hypridle")
    -- The wallpaper link (and the theme files) must exist before hyprpaper
    -- reads hyprpaper.conf. Guard with a cheap shell check so normal logins
    -- launch hyprpaper directly without paying mise + Node startup first.
    hl.exec_cmd("sh -c '"
        .. "[ -e \"$HOME/.local/state/initd/wallpaper\" ]"
        .. " && [ -f \"$HOME/.local/state/initd/theme.json\" ]"
        .. " && [ -f \"$HOME/.local/state/initd/rofi.rasi\" ]"
        .. " && [ -f \"$HOME/.local/state/initd/hyprlock.conf\" ]"
        .. " && [ -f \"$HOME/.config/gtk-3.0/gtk.css\" ]"
        .. " || node \"$HOME/.config/wallpaper.mjs\" ensure;"
        .. " exec hyprpaper'")
    hl.exec_cmd("nm-applet")
    -- blueman-applet runs headless (linux/setup.sh disables its StatusIcon
    -- plugin): the bar draws Bluetooth itself, and the applet stays only as
    -- BlueZ's pairing agent and OBEX receiver.
    hl.exec_cmd("blueman-applet")
    -- 1Password is autostarted because its SSH agent serves the GitHub and
    -- exe.dev keys (~/.ssh/config): without it running and unlocked, git
    -- push/pull and Ghostty's dev box windows fail with "Permission denied
    -- (publickey)". The cost is ~645 MB idle across three Electron processes
    -- on a 16 GB machine. It waits (up to 10 s) for the bar's tray watcher:
    -- Electron registers its tray icon once at startup and never retries, so
    -- started alongside Quickshell it ran with no icon at all. Order within
    -- the tray is not the reason -- the bar places icons by role.
    hl.exec_cmd("sh -c 'for i in $(seq 50); do busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1 && break; sleep 0.2; done; exec 1password --silent'")
end)

-- ── Media / hardware keys ─────────────────────────────────────────────────────
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("pactl set-sink-volume @DEFAULT_SINK@ +5%"),   { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("pactl set-sink-volume @DEFAULT_SINK@ -5%"),   { locked = true, repeating = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd("pactl set-sink-mute @DEFAULT_SINK@ toggle"),  { locked = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd("pactl set-source-mute @DEFAULT_SOURCE@ toggle"), { locked = true })
hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause",        hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioNext",         hl.dsp.exec_cmd("playerctl next"),       { locked = true })
hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd("playerctl previous"),   { locked = true })
-- Brightness follows the FOCUSED monitor (linux/scripts/brightness.sh, linked
-- to ~/.config/brightness.sh): brightnessctl for the laptop panel, DDC/CI via
-- ddcutil for an external monitor -- so in clamshell mode the keys reach the
-- Dell instead of a panel nobody can see. Repeats that land mid-write are
-- dropped by the script, so `repeating` is safe on the ~0.35 s DDC path.
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("~/.config/brightness.sh down"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("~/.config/brightness.sh up"),   { locked = true, repeating = true })

-- Screenshots land in ~/Pictures/Screenshots; region also copies to the clipboard.
-- linux/scripts/screenshot.mjs, linked by linux/scripts/config-links.mjs.
hl.bind("Print",                hl.dsp.exec_cmd("~/.config/screenshot.mjs full"))
hl.bind(mod .. " + SHIFT + s",  hl.dsp.exec_cmd("~/.config/screenshot.mjs region"))

-- ── Apps ──────────────────────────────────────────────────────────────────────
-- kitty is the default, local terminal; Ghostty (SUPER+t below) is the dev box
-- terminal on personal machines. kitty as the default is a memory decision,
-- not a taste one: Ghostty 1.3.1 leaks on window *lifecycle* (upstream #9433 /
-- #9786 / #10244 / #10269) — 69 → 204 MB across ~5 open/close cycles, held with zero
-- windows open, ~1 GB over a day of real use. kitty's fresh window peaked at
-- 162 MB on the same payload and gave all of it back on exit. Cold start
-- agrees: kitty ~223ms against Ghostty's ~680ms, which no Ghostty config knob
-- moves.
--
-- NEITHER is launched single-instance (`kitty --single-instance` /
-- `ghostty --gtk-single-instance`), and no Ghostty server is enabled. One
-- process owning every window is exactly what turns that leak into a
-- session-wide problem; separate processes hand the memory back on close.
--
-- No opacity flags on either: both terminals are opaque in their shared
-- configs, and anything Linux-only lives in a tracked per-OS config file
-- (kitty's linux.conf via `include ${KITTY_OS}.conf`; Ghostty's via the
-- linux.conf link linux/setup.sh places next to the shared config), so every
-- launcher agrees — these binds, rofi, .desktop entries, docker-menu.mjs. A
-- flag would only reach windows opened by that one keybind.
hl.bind(mod .. " + Return", hl.dsp.exec_cmd("kitty"))
hl.bind(mod .. " + t", hl.dsp.exec_cmd("ghostty"))
-- The browser follows the system default (xdg-settings, set to Brave by
-- linux/scripts/brave-profile.mjs) instead of naming one here, and launches
-- through its .desktop entry so it gets the same flags as the launcher and
-- xdg-open links — for Brave, native Wayland scaling (`--ozone-platform-hint=auto`).
-- Both Brave and Firefox open a new window when already running.
hl.bind(mod .. " + SHIFT + Return", hl.dsp.exec_cmd([[sh -c 'gtk-launch "$(xdg-settings get default-web-browser)"']]))
hl.bind(mod .. " + SHIFT + q", hl.dsp.window.close())
hl.bind(mod .. " + d",   hl.dsp.exec_cmd("qs ipc --any-display call bar toggleLauncher"))
-- Window switcher on Alt+Tab (AltTab.qml): the first press shows the open
-- windows most-recently-used first and focuses the previous one at once;
-- each further Alt+Tab while the row is up (0.6 s after the last press)
-- focuses the next one along, Alt+Shift+Tab the one back. No "release Alt to
-- commit": Hyprland suppresses a bare Alt release bind once Alt+Tab has fired
-- (src/keybinds/Manager.cpp, suppressSubChords; a release bind inside a
-- submap never matches either, since a release is resolved against the
-- submap active at the key's PRESS), so the switch happens on the press.
hl.bind("ALT + Tab",         hl.dsp.exec_cmd("qs ipc --any-display call bar altTab 1"))
hl.bind("ALT + SHIFT + Tab", hl.dsp.exec_cmd("qs ipc --any-display call bar altTab -1"))
-- Keyboard's dedicated "Copilot" key: the kernel has no keycode for it, so
-- the firmware sends a synthetic Super+Shift+F23 chord instead (confirmed
-- via `libinput debug-events`). Wired to the same app launcher as mod+d.
hl.bind(mod .. " + SHIFT + F23", hl.dsp.exec_cmd("qs ipc --any-display call bar toggleLauncher"))
-- Toggle night light (4500 K via night-light.service; a schedule keeps it on
-- 19:00–07:00, and this manual toggle stands until the next boundary)
hl.bind(mod .. " + SHIFT + n", hl.dsp.exec_cmd("~/.config/night-light-toggle.mjs"))

-- Lock now / lock-session (hypridle runs hyprlock on loginctl lock-session)
-- Ctrl+Super+Q mirrors macOS's Ctrl+Cmd+Q; $mod+Shift+X kept as the original.
hl.bind(mod .. " + CTRL + q",  hl.dsp.exec_cmd("loginctl lock-session"))
hl.bind(mod .. " + SHIFT + x", hl.dsp.exec_cmd("loginctl lock-session"))

-- ── Focus / move (i3 vim keys + arrows) ──────────────────────────────────────
-- One table drives focus, move and the resize submap below. Each direction is
-- reachable by its vim key and its arrow key.
local directions = {
    { keys = { "h", "Left" },  dir = "l", dx = -40, dy = 0 },
    { keys = { "j", "Down" },  dir = "d", dx = 0,   dy = 40 },
    { keys = { "k", "Up" },    dir = "u", dx = 0,   dy = -40 },
    { keys = { "l", "Right" }, dir = "r", dx = 40,  dy = 0 },
}
for _, d in ipairs(directions) do
    for _, key in ipairs(d.keys) do
        hl.bind(mod .. " + " .. key,           hl.dsp.focus({ direction = d.dir }))
        hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ direction = d.dir }))
    end
end

-- ── Splits / layout ───────────────────────────────────────────────────────────
-- i3 "split h/v" → dwindle preselect for the next window.
hl.bind(mod .. " + b", hl.dsp.layout("preselect r"))
hl.bind(mod .. " + v", hl.dsp.layout("preselect d"))

hl.bind(mod .. " + f", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))
-- Preserve all tiled splits while using the full output: hide the bar and
-- release its exclusive screen space without changing window state.
-- Every `qs ipc` here passes --any-display: Quickshell records its display as
-- "unk" however it is launched, so without it the call matches no instance and
-- silently does nothing. This machine only ever runs one session.
hl.bind(mod .. " + SHIFT + f", hl.dsp.exec_cmd("qs ipc --any-display call bar toggle"))
-- Quick settings: toggles, sliders, media, power and notification history.
-- Wallpapers: the picker, and the next one in the current collection. Each
-- re-themes the desktop from the new wallpaper (linux/scripts/theme.mjs).
hl.bind(mod .. " + SHIFT + w", hl.dsp.exec_cmd("node ~/.config/wallpaper.mjs pick"))
hl.bind(mod .. " + CTRL + w",  hl.dsp.exec_cmd("node ~/.config/wallpaper.mjs next"))
hl.bind(mod .. " + a", hl.dsp.exec_cmd("qs ipc --any-display call bar togglePanel"))
-- Workspace overview: every workspace with still previews of its windows.
hl.bind(mod .. " + o", hl.dsp.exec_cmd("qs ipc --any-display call bar toggleOverview"))

-- i3 stacking/tabbed layouts → Hyprland groups (a group renders as tabs).
-- $mod+w and $mod+s both toggle the group (Hyprland has no separate stacked
-- mode); $mod+e leaves/toggles the split, as in i3.
hl.bind(mod .. " + w", hl.dsp.group.toggle())
hl.bind(mod .. " + s", hl.dsp.group.toggle())
hl.bind(mod .. " + e", hl.dsp.layout("togglesplit"))
-- Cycle to the next tab inside the focused group.
hl.bind(mod .. " + g", hl.dsp.group.next())

hl.bind(mod .. " + SHIFT + space", hl.dsp.window.float({ action = "toggle" }))
-- i3's "focus mode_toggle" (jump between tiling and floating layers) has no
-- exact Hyprland dispatcher; cyclenext floating focuses the floating layer,
-- directional focus ($mod+h/j/k/l) crosses back.
hl.bind(mod .. " + space", hl.dsp.window.cycle_next({ next = true, floating = true }))

-- i3 "focus parent" has no Hyprland equivalent (no container tree).

-- Drag windows with $mod + mouse (i3 floating_modifier / tiling_drag)
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize())

-- ── Workspaces ────────────────────────────────────────────────────────────────
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }))
    -- move focused container to workspace (i3 default: don't follow)
    hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i, follow = false }))
end

-- Scratchpad overlay workspace: one keystroke to pull down quick notes/tools
-- without disturbing workspaces 1..10.
hl.bind(mod .. " + grave",         hl.dsp.workspace.toggle_special("scratch"))
hl.bind(mod .. " + SHIFT + grave", hl.dsp.window.move({ workspace = "special:scratch", follow = false }))

-- ── Reload / exit ─────────────────────────────────────────────────────────────
-- Hyprland reloads config live, monitor rules included, so i3's "reload",
-- "restart" and "re-apply layout" keys collapsed into this one. hyprmoncfgd
-- handles hotplug and lid events on its own.
hl.bind(mod .. " + SHIFT + c", hl.dsp.exec_cmd("hyprctl reload && notify-send \"Hyprland\" \"Config reloaded\""))
hl.bind(mod .. " + SHIFT + e", hl.dsp.exec_cmd(
    "bash -c '[ \"$(printf \"No\\nYes\" | rofi -dmenu -p \"Exit Hyprland?\")\" = \"Yes\" ] && hyprctl dispatch \"hl.dsp.exit()\"'"
))

-- ── Resize mode (i3 mode "resize" → Hyprland submap) ─────────────────────────
hl.bind(mod .. " + r", hl.dsp.submap("resize"))
hl.define_submap("resize", function()
    for _, d in ipairs(directions) do
        for _, key in ipairs(d.keys) do
            hl.bind(key, hl.dsp.window.resize({ x = d.dx, y = d.dy, relative = true }), { repeating = true })
        end
    end
    hl.bind("Return", hl.dsp.submap("reset"))
    hl.bind("Escape", hl.dsp.submap("reset"))
    hl.bind(mod .. " + r", hl.dsp.submap("reset"))
end)

-- ── Look & feel ───────────────────────────────────────────────────────────────
hl.config({
    -- gaps_in is per-side, so 5 gives i3's 10px between windows; the outer gap
    -- grew from i3's 4 to 14 to let the rounded corners and blur breathe.
    general = {
        gaps_in = 6,
        gaps_out = 14,
        -- Crisp 2px neutral specular rim on the focused window (renders evenly
        -- at 1.33x fractional scale) and a subtle hairline on inactive windows.
        border_size = 2,
        col = {
            active_border = "rgba(ffffff5c)",
            inactive_border = "rgba(ffffff18)",
        },
        layout = "dwindle",
        resize_on_border = true,
        -- Floating windows snap to each other and to the screen edge while
        -- dragged, instead of landing a few pixels off.
        snap = {
            enabled = true,
        },
    },

    dwindle = {
        preserve_split = true,
        -- 0 (default) splits toward the mouse position; 2 = new window always
        -- opens right/bottom, like i3.
        force_split = 2,
    },

    group = {
        col = {
            -- Same subtle neutral hairline rim as general.col above.
            border_active = "rgba(ffffff5c)",
            border_inactive = "rgba(ffffff18)",
        },
        groupbar = {
            font_family = "Inter",
            font_size = 11,
            font_weight_active = "semibold",
            height = 22,
            rounding = 8,
            indicator_height = 0,
            gaps_in = 4,
            gaps_out = 4,
            keep_upper_gap = true,
            text_padding = 8,
            -- Pill-style tabs matching Quickshell instead of flat full-bleed
            -- bars; subtle translucent blue for active, dark glass for inactive.
            gradients = false,
            col = {
                active = "rgba(a6c5e840)",
                inactive = "rgba(1d202b99)",
            },
            text_color = "rgb(ececf1)",
            text_color_inactive = "rgb(aeb4c3)",
        },
    },

    -- App windows are opaque (2026-11-09): 0.96 everywhere meant Hyprland
    -- blurred and composited the 4K frame behind every window on this iGPU.
    -- kitty followed on 2026-11-20; the bar and panels keep theirs as layers.
    decoration = {
        rounding = 12,
        -- 2 is a circular corner; 3 flattens the curve into the squircle that
        -- macOS and iOS windows use, which reads as softer at the same radius.
        rounding_power = 3,
        -- Same focused and unfocused: the active border is the only focus cue,
        -- so nothing else changes when focus moves.
        active_opacity = 1.0,
        inactive_opacity = 1.0,
        fullscreen_opacity = 1.0,
        blur = {
            enabled = true,
            size = 8,
            -- Each pass is a full-screen sample of a 2560x1600 buffer, and this
            -- is a Wildcat Lake iGPU sharing system memory. Two passes look the
            -- same as three and leave more headroom.
            passes = 2,
            -- Subtle frosted-glass vibrancy and micro-grain: applies only to
            -- layers (bar, dropdowns, Quick Settings, rofi) because app windows
            -- are excluded via no-blur-apps below.
            vibrancy = 0.16,
            vibrancy_darkness = 0.2,
            noise = 0.01,
            brightness = 0.95,
            ignore_opacity = true,
            new_optimizations = true,
            -- Blur the cached wallpaper instead of re-sampling live windows
            -- underneath on every frame (benefits translucent layers too).
            xray = true,
            -- Off globally: app windows are opaque (no-blur-apps below), so
            -- GTK popovers and app menus should not pull a 4K blur pass on this
            -- iGPU. Quickshell bar popups opt in via blur_popups on its rule.
            popups = false,
        },
        -- No dimming on normal focus changes: the active border carries focus.
        -- Gently dim behind modal dialogs and the launcher (rofi) for depth.
        dim_inactive = false,
        dim_modal = true,
        dim_around = 0.22,
        -- Wide, soft drop shadow lifts floating dialogs/popups off the desktop;
        -- tiled windows disable shadows via no-shadow-tiled below to save GPU
        -- shader work on 95% of frames.
        shadow = {
            enabled = true,
            range = 22,
            render_power = 3,
            color = "rgba(00000055)",
            color_inactive = "rgba(00000055)",
        },
        -- Off: it samples the framebuffer again on every frame of a move or
        -- resize, which is exactly when the compositor is already busiest, and
        -- the trail it buys is barely visible on an iGPU that cannot keep the
        -- frame rate up while drawing it.
        motion_blur = {
            enabled = false,
        },
    },

    animations = {
        enabled = true,
    },

    misc = {
        font_family = "Inter",
        force_default_wallpaper = 0,
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        -- Smoothly interpolate manual resizes ($mod+r) and mouse-dragged
        -- window rearrangements instead of snapping between positions.
        animate_manual_resizes = true,
        animate_mouse_windowdragging = true,
        -- Safety net: if hypridle ever exits while DPMS is off, pressing any
        -- key still wakes the display directly from the compositor.
        key_press_enables_dpms = true,
        -- Let a new hyprlock take over a session whose lock client died or
        -- lost its surfaces (an output vanishing mid-lock, as the external
        -- monitor's USB-C link does on resume). Without it the only way out
        -- of a stuck lock is logging out. The session stays locked either way:
        -- this only permits another lock client to claim it. Recovery from a
        -- TTY is in docs/linux-monitors.md.
        allow_session_lock_restore = true,
    },

    ecosystem = {
        no_update_news = true,
        no_donation_nag = true,
    },

    -- Fullscreen surfaces scan out straight to the display, skipping the composite
    -- pass entirely (video, games). No effect on tiled/windowed rendering.
    render = {
        direct_scanout = true,
        -- Triple buffering only when a frame is about to be missed, which on
        -- this iGPU is a busy blur frame; otherwise double buffering and its
        -- lower latency.
        new_render_scheduling = true,
    },

    -- Crisp XWayland apps under fractional scale.
    xwayland = {
        force_zero_scaling = true,
    },

    -- Jump back to previous workspace on repeated press.
    binds = {
        workspace_back_and_forth = true,
    },
})

-- ── Window and layer rules ────────────────────────────────────────────────────
-- Rule opacity multiplies decoration.active/inactive_opacity unless each value
-- carries `override`, and both multiply the client's own background alpha.

-- No blur behind any app window: they are opaque now, and a client that draws
-- its own alpha (a GTK popover, a translucent app background) would otherwise
-- still pull a 4K blur pass. Layers (bar, rofi, panels) are unaffected.
hl.window_rule({
    name = "no-blur-apps",
    match = { class = ".*" },
    no_blur = true,
})

-- Skip drop shadows on tiled windows (keep them on floating dialogs/popups
-- where depth is actually visible) to save GPU shadow passes on normal frames.
hl.window_rule({
    name = "no-shadow-tiled",
    match = { float = false },
    no_shadow = true,
})

-- Ignore client maximize requests so apps never fight the tiling layout.
hl.window_rule({
    name = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

-- Fix XWayland drag-and-drop ghost popups stealing focus.
hl.window_rule({
    name = "fix-xwayland-drags",
    match = {
        class = "^$",
        title = "^$",
        xwayland = true,
        float = true,
        fullscreen = false,
        pin = false,
    },
    no_focus = true,
})

-- Ghostty and kitty: explicitly mark opaque so Hyprland knows nothing under
-- them needs drawing, whatever alpha the client reports, keeping keystroke
-- echoes to a single plain surface update on this iGPU.
hl.window_rule({
    name = "terminal-opaque",
    match = { class = "^(com\\.mitchellh\\.ghostty|kitty)$" },
    opaque = true,
})

-- Float and center system utility dialogs at clean proportions instead of
-- tiling them across half the screen.
hl.window_rule({
    name = "float-system-utilities",
    match = { class = "^(org\\.pulseaudio\\.pavucontrol|pavucontrol|blueman-manager|nm-connection-editor)$" },
    float = true,
    center = true,
    size = "920 620",
})

hl.window_rule({
    name = "float-portals-and-auth",
    match = { class = "^(xdg-desktop-portal-gtk|polkit-mate-authentication-agent-1)$" },
    float = true,
    center = true,
})

hl.window_rule({
    name = "float-1password-quick-access",
    match = { class = "^1password$", title = "^Quick Access" },
    float = true,
    center = true,
})

-- Blur the wallpaper behind Quickshell's translucent island and its bar popups
-- (AudioMenu, DockerMenu, CalendarPopup) while ignoring the transparent margin.
hl.layer_rule({
    name = "quickshell-bar-blur",
    match = { namespace = "quickshell-bar" },
    blur = true,
    blur_popups = true,
    ignore_alpha = 0.20,
})

-- The same frosted glass for Quickshell's transient surfaces: the volume and
-- brightness indicator, notification banners, quick settings, overview, and
-- Alt+Tab switcher. Each exists only while shown, so the blur costs nothing
-- the rest of the time.
-- The launcher (rofi): same frosted card. ignore_alpha keeps the blur to the
-- card itself, not the transparent margin around it.
hl.layer_rule({
    name = "rofi-blur",
    match = { namespace = "^rofi$" },
    blur = true,
    dim_around = true,
    ignore_alpha = 0.20,
})

hl.layer_rule({
    name = "quickshell-launcher-blur",
    match = { namespace = "^quickshell-launcher$" },
    blur = true,
    dim_around = true,
    ignore_alpha = 0.20,
    no_anim = true,
})

hl.layer_rule({
    name = "quickshell-overlay-blur",
    match = { namespace = "^quickshell-(osd|notifications|panel|overview|switcher)$" },
    blur = true,
    ignore_alpha = 0.20,
})

-- Alt+Tab auto-hides 600 ms after the last press; skip layersIn/Out animation
-- so the switcher feels instant.
hl.layer_rule({
    name = "switcher-no-anim",
    match = { namespace = "^quickshell-switcher$" },
    no_anim = true,
})

hl.curve("easeOut", { type = "bezier", points = { { 0.22, 1 }, { 0.36, 1 } } })
-- Critically-damped spring (zero bounce) for layout moves and resizes:
-- preserves momentum when chaining moves/resizes quickly, while window opens,
-- closes, and workspace swipes glide smoothly (~200-240 ms) instead of snapping.
hl.curve("smoothMove", { type = "spring", mass = 1, stiffness = 240, damping = 31 })
hl.animation({ leaf = "border",      enabled = true, speed = 2.2, bezier = "easeOut" })
hl.animation({ leaf = "windows",     enabled = true, speed = 2.2, bezier = "easeOut", style = "popin 92%" })
hl.animation({ leaf = "windowsIn",   enabled = true, speed = 2.2, bezier = "easeOut", style = "popin 92%" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 2.8, spring = "smoothMove" })
hl.animation({ leaf = "windowsOut",  enabled = true, speed = 1.8, bezier = "easeOut", style = "popin 94%" })
hl.animation({ leaf = "fade",        enabled = true, speed = 2.0, bezier = "easeOut" })
hl.animation({ leaf = "fadeIn",      enabled = true, speed = 2.0, bezier = "easeOut" })
hl.animation({ leaf = "layersIn",    enabled = true, speed = 2.0, bezier = "easeOut", style = "popin 96%" })
hl.animation({ leaf = "layersOut",   enabled = true, speed = 1.6, bezier = "easeOut", style = "fade" })
-- slidefade 15% at ~240 ms: fluid macOS-like workspace glide without bounce.
hl.animation({ leaf = "workspaces",  enabled = true, speed = 2.4, bezier = "easeOut", style = "slidefade 15%" })

-- Each Quickshell surface enters from where it lives: banners from the right
-- edge, quick settings and the volume/brightness pill down from
-- the bar. (The launcher keeps the layersIn popin.) Same layersIn timing.
hl.layer_rule({ name = "notifications-slide", match = { namespace = "^quickshell-notifications$" }, animation = "slide right" })
hl.layer_rule({ name = "panel-slide",         match = { namespace = "^quickshell-panel$" },         animation = "slide top" })
hl.layer_rule({ name = "osd-slide",           match = { namespace = "^quickshell-osd$" },           animation = "slide top" })

-- Keep the loader line below verbatim: hyprmoncfg (1.17+) owns it, checks after every
-- reload that its rules actually ran, and rewrites it in this exact form if not. It is
-- guarded, so a fresh bootstrap with no generated file yet simply keeps the static
-- hl.monitor() fallbacks above until the first profile is applied.

-- Added by hyprmoncfg: its generated monitor rules load last, so nothing before this can override the applied layout.
do local path = os.getenv("HOME") .. "/.config/hypr/hyprmoncfg-monitors.lua"; local file = io.open(path, "r"); if file then file:close(); dofile(path) end end
