-- Hyprland's Lua config. The reasons behind it are in docs/hyprland.md, and
-- everything about monitors is in docs/linux-monitors.md. A setting that
-- equals Hyprland's default is left out.
-- Check an edit with `Hyprland --verify-config --config <path>`.

local mod = "SUPER"

-- ── Environment ───────────────────────────────────────────────────────────────
-- GDM does not start fish, so its PATH has no mise shims for the Node helpers.
local home = os.getenv("HOME")
hl.env("PATH", home .. "/.local/share/mise/shims:" .. home .. "/.local/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin"))

-- Breeze when installed, else Adwaita, which every Fedora has. linux/setup.sh
-- makes the same choice, and sets the same size, for GTK.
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

-- Qt apps take their palette from the GTK theme.
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "gtk3")

-- No accessibility bus (~15 MB, two processes). Drop both for a screen reader.
hl.env("GTK_A11Y", "none")
hl.env("NO_AT_BRIDGE", "1")

-- Slightly heavier text, as on macOS. cff is OTF faces, autofitter TrueType.
hl.env("FREETYPE_PROPERTIES", "cff:no-stem-darkening=0 autofitter:no-stem-darkening=0")

-- ── Monitors ──────────────────────────────────────────────────────────────────
-- Fallbacks only: hyprmoncfg's profile, loaded on the last line, wins.
-- cm = "edid" maps sRGB into the panel's wider P3 gamut.
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = "1.33333", cm = "edid" })
hl.monitor({ output = "",      mode = "preferred", position = "auto", scale = "1.33333" })
-- Keep these two at the mode and scale of their saved profiles: hyprlock can
-- lose its surface when a hotplugged monitor changes mode while locked.
hl.monitor({ output = "desc:Dell Inc. DELL U2725QE 3VSH584", mode = "3840x2160@60",  position = "auto", scale = "1.33333" })
hl.monitor({ output = "desc:BNQ BenQ RD320U V9R01600019",    mode = "3840x2160@60",  position = "auto", scale = "1.06667" })

-- ── Input ─────────────────────────────────────────────────────────────────────
hl.config({
    -- linux/setup.sh mirrors the keyboard settings into GNOME.
    input = {
        kb_options = "ctrl:nocaps",
        repeat_delay = 225,
        repeat_rate = 35,
        touchpad = {
            natural_scroll = true,
        },
    },
    cursor = {
        hide_on_key_press = true,
        inactive_timeout = 5,
    },
    -- A shorter, snappier swipe than the default, closer to macOS Spaces.
    gestures = {
        workspace_swipe_distance = 220,
        workspace_swipe_cancel_ratio = 0.2,
        workspace_swipe_min_speed_to_force = 12,
    },
})

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
-- 3-finger swipe up toggles Mission Control (Workspace Overview).
hl.gesture({ fingers = 3, direction = "up", action = function()
    hl.exec_cmd("qs ipc --any-display call bar toggleOverview")
end })

-- ── Autostart ─────────────────────────────────────────────────────────────────
-- XDG autostart never fires under Hyprland, so everything is started here.
-- Hyprland runs each command through /bin/sh. One that starts with `[` would
-- be read as window rules, so use `test`.
local session_vars = "WAYLAND_DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORM QT_QPA_PLATFORMTHEME XCURSOR_THEME XCURSOR_SIZE GTK_A11Y NO_AT_BRIDGE FREETYPE_PROPERTIES"
hl.on("hyprland.start", function()
    -- Hand the environment to D-Bus and systemd, then reach
    -- graphical-session.target, which starts hyprmoncfgd and the bar. If the
    -- unit outlived a crash they hold the old environment: restart them.
    hl.exec_cmd("dbus-update-activation-environment --systemd " .. session_vars .. [[ &&
        if systemctl --user is-active --quiet initd-hyprland-session.service; then
            systemctl --user restart hyprmoncfgd.service initd-quickshell.service
            systemctl --user start night-light-schedule.service || true
        else
            systemctl --user start initd-hyprland-session.service
        fi]])

    -- Password prompts for pkexec and 1Password's system unlock.
    hl.exec_cmd("/usr/libexec/polkit-mate-authentication-agent-1")
    hl.exec_cmd("hypridle")
    -- hyprpaper needs the wallpaper link first. The tests skip Node's startup
    -- on a normal login, when every generated file is already there.
    hl.exec_cmd([[state="$HOME/.local/state/initd"
        test -e "$state/wallpaper" &&
            test -f "$state/theme.json" &&
            test -f "$state/rofi.rasi" &&
            test -f "$state/hyprlock.conf" &&
            test -f "$HOME/.config/gtk-3.0/gtk.css" ||
            node "$HOME/.config/wallpaper.mjs" ensure
        exec hyprpaper]])
    -- Both headless: NetworkManager's password prompts, and BlueZ's pairing
    -- agent and file receiver. The bar draws Wi-Fi and Bluetooth itself.
    hl.exec_cmd("nm-applet")
    hl.exec_cmd("blueman-applet")
    -- 1Password is the SSH agent for GitHub and the dev box. It registers its
    -- tray icon once and never retries, so wait up to 10 s for the bar.
    hl.exec_cmd([[for i in $(seq 50); do
            busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1 && break
            sleep 0.2
        done
        exec 1password --silent]])
end)

-- ── Media / hardware keys ─────────────────────────────────────────────────────
-- Native PipeWire control via wpctl (-l 1.0 caps volume at 100%).
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),        { locked = true, repeating = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),       { locked = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),     { locked = true })
hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause",        hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioNext",         hl.dsp.exec_cmd("playerctl next"),       { locked = true })
hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd("playerctl previous"),   { locked = true })
-- The focused monitor's brightness, laptop panel or external.
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("~/.config/brightness.sh down"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("~/.config/brightness.sh up"),   { locked = true, repeating = true })

-- Saved to ~/Pictures/Screenshots; region also copies to the clipboard.
hl.bind("Print",                hl.dsp.exec_cmd("~/.config/screenshot.mjs full"))
hl.bind(mod .. " + SHIFT + s",  hl.dsp.exec_cmd("~/.config/screenshot.mjs region"))

-- ── Apps ──────────────────────────────────────────────────────────────────────
-- No flags on the terminals: a flag reaches only this bind's windows, and one
-- shared process makes Ghostty's memory leak permanent (docs/terminals.md).
hl.bind(mod .. " + Return", hl.dsp.exec_cmd("kitty"))
hl.bind(mod .. " + t", hl.dsp.exec_cmd("ghostty"))
-- The default browser through its .desktop entry, so it keeps those flags.
hl.bind(mod .. " + SHIFT + Return", hl.dsp.exec_cmd([[gtk-launch "$(xdg-settings get default-web-browser)"]]))
hl.bind(mod .. " + SHIFT + q", hl.dsp.window.close())

-- The bar's own surfaces. Every `qs ipc` needs --any-display, or it matches no
-- instance and silently does nothing.
hl.bind(mod .. " + d",           hl.dsp.exec_cmd("qs ipc --any-display call bar toggleLauncher"))
-- The keyboard's Copilot key, which sends Super+Shift+F23.
hl.bind(mod .. " + SHIFT + F23", hl.dsp.exec_cmd("qs ipc --any-display call bar toggleLauncher"))
hl.bind(mod .. " + a",           hl.dsp.exec_cmd("qs ipc --any-display call bar togglePanel"))
hl.bind(mod .. " + o",           hl.dsp.exec_cmd("qs ipc --any-display call bar toggleOverview"))
-- Hide the bar and give its space to the windows.
hl.bind(mod .. " + SHIFT + f",   hl.dsp.exec_cmd("qs ipc --any-display call bar toggle"))
-- Switches on the press: Hyprland cannot report the Alt release here.
hl.bind("ALT + Tab",             hl.dsp.exec_cmd("qs ipc --any-display call bar altTab 1"))
hl.bind("ALT + SHIFT + Tab",     hl.dsp.exec_cmd("qs ipc --any-display call bar altTab -1"))

hl.bind(mod .. " + SHIFT + w", hl.dsp.exec_cmd("node ~/.config/wallpaper.mjs pick"))
hl.bind(mod .. " + CTRL + w",  hl.dsp.exec_cmd("node ~/.config/wallpaper.mjs next"))
-- Night light; the schedule takes over again at the next 19:00 or 07:00.
hl.bind(mod .. " + SHIFT + n", hl.dsp.exec_cmd("~/.config/night-light-toggle.mjs"))

-- Ctrl+Super+Q is macOS's lock key.
hl.bind(mod .. " + CTRL + q",  hl.dsp.exec_cmd("loginctl lock-session"))
hl.bind(mod .. " + SHIFT + x", hl.dsp.exec_cmd("loginctl lock-session"))

-- ── Focus / move ──────────────────────────────────────────────────────────────
-- One table drives focus, move and the resize submap below.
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
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize())

-- ── Layout ────────────────────────────────────────────────────────────────────
-- Where the next window opens: right or below.
hl.bind(mod .. " + b", hl.dsp.layout("preselect r"))
hl.bind(mod .. " + v", hl.dsp.layout("preselect d"))
hl.bind(mod .. " + e", hl.dsp.layout("togglesplit"))
hl.bind(mod .. " + f", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }))

-- Groups draw as tabs. i3 had two keys for this, so both work.
hl.bind(mod .. " + w", hl.dsp.group.toggle())
hl.bind(mod .. " + s", hl.dsp.group.toggle())
hl.bind(mod .. " + g", hl.dsp.group.next())

hl.bind(mod .. " + SHIFT + space", hl.dsp.window.float({ action = "toggle" }))
-- Focus the floating windows; $mod+h/j/k/l goes back to the tiled ones.
hl.bind(mod .. " + space", hl.dsp.window.cycle_next({ next = true, floating = true }))

-- ── Workspaces ────────────────────────────────────────────────────────────────
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i, follow = false }))
end

-- A scratchpad that drops over whichever workspace is showing.
hl.bind(mod .. " + grave",         hl.dsp.workspace.toggle_special("scratch"))
hl.bind(mod .. " + SHIFT + grave", hl.dsp.window.move({ workspace = "special:scratch", follow = false }))

-- ── Reload / exit ─────────────────────────────────────────────────────────────
hl.bind(mod .. " + SHIFT + c", hl.dsp.exec_cmd("hyprctl reload && notify-send \"Hyprland\" \"Config reloaded\""))
hl.bind(mod .. " + SHIFT + e", hl.dsp.exec_cmd(
    [[test "$(printf 'No\nYes' | rofi -dmenu -p 'Exit Hyprland?')" = Yes && { systemctl --user stop initd-hyprland-session.service || true; hyprctl dispatch 'hl.dsp.exit()'; }]]
))

-- ── Resize mode ───────────────────────────────────────────────────────────────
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
-- macOS 27 Liquid Glass: continuous squircle corners, Hyprland 0.57 `haze`
-- pearlescent optical blur (luminance-reactive so dark backgrounds stay pure
-- obsidian with zero grey halo), subtle specular inner glow, elevated floating
-- shadows, and silky 120 Hz spring physics.
hl.config({
    general = {
        gaps_in = 6, -- per side, so 12 between tiled windows
        gaps_out = 10, -- shell.qml's bar margin must match
        -- Ultra-thin 1px specular glass rim catching light from top-left.
        border_size = 1,
        col = {
            active_border = { colors = { "rgba(e6f4ffbb)", "rgba(8cc8f266)", "rgba(ffffff34)" }, angle = 45 },
            inactive_border = { colors = { "rgba(ffffff24)", "rgba(8cc8f210)" }, angle = 45 },
        },
        resize_on_border = true,
        snap = {
            enabled = true,
        },
    },

    dwindle = {
        preserve_split = true,
        force_split = 2, -- new windows always open right or below, as in i3
    },

    group = {
        col = {
            border_active = { colors = { "rgba(e6f4ffbb)", "rgba(8cc8f266)", "rgba(ffffff34)" }, angle = 45 },
            border_inactive = { colors = { "rgba(ffffff24)", "rgba(8cc8f210)" }, angle = 45 },
        },
        -- Pill-shaped glass tabs, matching the bar.
        groupbar = {
            font_family = "Inter",
            font_size = 11,
            font_weight_active = "semibold",
            height = 24,
            rounding = 12,
            rounding_power = 3.2,
            indicator_height = 0,
            gaps_in = 4,
            gaps_out = 4,
            text_padding = 10,
            col = {
                active = "rgba(8cc8f244)",
                inactive = "rgba(111520aa)",
            },
            text_color = "rgb(f0f2f7)",
            text_color_inactive = "rgb(aeb4c3)",
        },
    },

    decoration = {
        rounding = 16,
        rounding_power = 3.6, -- Apple-style continuous squircle curvature
        -- Native Hyprland 0.57 Liquid Glass (`haze`): multi-pass Kawase blur
        -- with luminance-reactive pearlescent iridescence and live backdrop
        -- compositing (xray = false) on the shell, popups, rofi, and terminals.
        -- Unlike `acrylic`, `haze` scales its optical sheen by backdrop
        -- luminance, so dark wallpapers stay deep glass without a grey rim.
        -- Quick Settings' Liquid Glass slider overrides these live and persists
        -- them to ~/.local/state/initd/glass.lua.
        blur = {
            enabled = true,
            variant = "haze",
            size = 8,
            passes = 3,
            contrast = 1.06,
            brightness = 0.94,
            vibrancy = 0.28,
            vibrancy_darkness = 0.12,
            noise = 0.0,
            xray = false,
            special = true,
            popups = true,
            popups_ignorealpha = 0.20,
            haze = {
                intensity = 0.36,
                iridescence = 0.22,
            },
        },
        -- Subtle specular inner glass edge illumination on active windows.
        glow = {
            enabled = true,
            range = 14,
            render_power = 3,
            color = { colors = { "rgba(e4f2ff2c)", "rgba(8cc8f218)", "rgba(ffffff0e)" }, angle = 45 },
            color_inactive = "rgba(ffffff08)",
        },
        dim_around = 0.28,
        shadow = {
            enabled = true,
            range = 34,
            render_power = 3,
            offset = { 0, 8 },
            color = "rgba(0000005c)",
            color_inactive = "rgba(00000032)",
        },
    },

    misc = {
        font_family = "Inter",
        force_default_wallpaper = 0,
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        -- Let apps that request activation (e.g. clicking a link) take focus at once.
        focus_on_activate = true,
        -- Cap background/unfocused window redraws (default 15) without affecting focused apps.
        render_unfocused_fps = 10,
        -- Any key wakes the screen, even if hypridle has died.
        key_press_enables_dpms = true,
        -- Smoothly interpolate keyboard ($mod+r) and mouse border resizes
        -- through the fast critically-damped macResize spring.
        animate_manual_resizes = true,
        -- A new hyprlock may take over when the old one died. The session
        -- stays locked throughout (docs/linux-monitors.md has the recovery).
        allow_session_lock_restore = true,
    },

    ecosystem = {
        no_update_news = true,
        no_donation_nag = true,
    },

    render = {
        direct_scanout = true, -- fullscreen video and games skip compositing
        new_render_scheduling = true, -- a third buffer only when a frame would be late
    },

    -- Sharp XWayland apps under fractional scale.
    xwayland = {
        force_zero_scaling = true,
    },

    binds = {
        workspace_back_and_forth = true,
    },
})

-- ── Window rules ──────────────────────────────────────────────────────────────
-- Keep browsers and general apps crisp, opaque and unblurred; opt terminals
-- back into native acrylic Liquid Glass below.
hl.window_rule({
    name = "no-blur-apps",
    match = { class = ".*" },
    no_blur = true,
})

-- Liquid Glass terminals (kitty & Ghostty set background opacity in linux.conf
-- so text stays 100% crisp while their backdrop refracts smoothly).
hl.window_rule({
    name = "glass-terminals",
    match = { class = "^(com\\.mitchellh\\.ghostty|kitty)$" },
    no_blur = false,
})

-- Shadows only where they show cleanly: on floating windows.
hl.window_rule({
    name = "no-shadow-tiled",
    match = { float = false },
    no_shadow = true,
})

hl.window_rule({
    name = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

-- XWayland drag-and-drop ghosts would steal focus.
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

-- ── Layer rules ───────────────────────────────────────────────────────────────
-- Liquid Glass for the bar, its popups, panels and rofi. ignore_alpha masks
-- the transparent margin and anti-aliased corner pixels outside each card.
hl.layer_rule({
    name = "quickshell-bar-blur",
    match = { namespace = "quickshell-bar" },
    blur = true,
    blur_popups = true,
    ignore_alpha = 0.20,
})

-- The wallpaper picker and the exit prompt.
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

-- Fallback notification daemon (only active if Quickshell is stopped).
hl.layer_rule({
    name = "dunst-blur",
    match = { namespace = "^notifications$" },
    blur = true,
    ignore_alpha = 0.20,
})

-- The Alt+Tab row is up for only 0.6 s; its card animates cleanly inside QML.
hl.layer_rule({
    name = "switcher-no-anim",
    match = { namespace = "^quickshell-switcher$" },
    no_anim = true,
})

-- Each surface enters from the edge it lives on.
hl.layer_rule({ name = "notifications-slide", match = { namespace = "^quickshell-notifications$" }, animation = "slide right" })
hl.layer_rule({ name = "panel-slide",         match = { namespace = "^quickshell-panel$" },         animation = "slide top" })
hl.layer_rule({ name = "osd-slide",           match = { namespace = "^quickshell-osd$" },           animation = "slide top" })

-- ── Animations ────────────────────────────────────────────────────────────────
-- Ultra-fast, crisp 120 Hz ease-out curves: existing tiled windows immediately
-- clear room (`windowsMove` at ~90 ms) as new panes pop cleanly into place
-- (`windowsIn` at ~100 ms), with zero spring lag or slow settle tail.
hl.curve("macFluid", { type = "bezier", points = { { 0.05, 0.96 }, { 0.10, 1.00 } } })

hl.animation({ leaf = "border",           enabled = true, speed = 1.0,  bezier = "macFluid" })
hl.animation({ leaf = "windows",          enabled = true, speed = 1.0,  bezier = "macFluid", style = "popin 92%" })
hl.animation({ leaf = "windowsIn",        enabled = true, speed = 1.0,  bezier = "macFluid", style = "popin 92%" })
hl.animation({ leaf = "windowsMove",      enabled = true, speed = 0.9,  bezier = "macFluid" })
hl.animation({ leaf = "windowsOut",       enabled = true, speed = 0.9,  bezier = "macFluid", style = "popin 94%" })
hl.animation({ leaf = "fade",             enabled = true, speed = 1.0,  bezier = "macFluid" })
hl.animation({ leaf = "fadeIn",           enabled = true, speed = 0.85, bezier = "macFluid" })
hl.animation({ leaf = "fadeOut",          enabled = true, speed = 0.75, bezier = "macFluid" })
hl.animation({ leaf = "fadeDim",          enabled = true, speed = 1.0,  bezier = "macFluid" })
hl.animation({ leaf = "layersIn",         enabled = true, speed = 1.1,  bezier = "macFluid", style = "popin 95%" })
hl.animation({ leaf = "layersOut",        enabled = true, speed = 0.85, bezier = "macFluid", style = "fade" })
hl.animation({ leaf = "workspaces",       enabled = true, speed = 1.3,  bezier = "macFluid", style = "slidefade 12%" })
hl.animation({ leaf = "specialWorkspace", enabled = true, speed = 1.2,  bezier = "macFluid", style = "slidefadevert -8%" })

-- Optional Liquid Glass slider override written by Quickshell's Control Center
-- (linux/configs/quickshell/glass-state.mjs). Ignored when absent.
do
    local path = home .. "/.local/state/initd/glass.lua"
    local file = io.open(path, "r")
    if file then
        file:close()
        dofile(path)
    end
end

-- hyprmoncfg owns the line below and rewrites it if it changes: keep it
-- verbatim, and last. It does nothing until a profile has been applied.

-- Added by hyprmoncfg: its generated monitor rules load last, so nothing before this can override the applied layout.
do local path = os.getenv("HOME") .. "/.config/hypr/hyprmoncfg-monitors.lua"; local file = io.open(path, "r"); if file then file:close(); dofile(path) end end
