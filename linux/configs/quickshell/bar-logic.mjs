// Pure presentation logic for the bar, kept out of the QML so it can be tested
// with `node --test` like every other .mjs in this repo. Imported by shell.qml
// and AudioMenu.qml as an ES module; QML keeps the thin wrappers that read its
// own properties, so nothing here touches Quickshell state.
//
// Everything below is ordering-sensitive on purpose - see the comments.

export function clockMinutes(value) {
    const match = /(\d{1,2}):(\d{2})/.exec(value);
    if (!match)
        return -1;
    let hours = parseInt(match[1], 10);
    const minutes = parseInt(match[2], 10);
    if (/PM/i.test(value) && hours < 12)
        hours += 12;
    if (/AM/i.test(value) && hours === 12)
        hours = 0;
    return hours * 60 + minutes;
}

// `minutes` is the caller's clock reading, so the caller owns "now" and this
// stays a function of its arguments.
export function isNight(sunriseText, sunsetText, minutes) {
    const sunrise = clockMinutes(sunriseText);
    const sunset = clockMinutes(sunsetText);
    if (sunrise < 0 || sunset < 0)
        return false;
    return minutes < sunrise || minutes >= sunset;
}

// WWO condition names are a fixed vocabulary ("Patchy light rain with
// thunder", "Moderate or heavy sleet showers", ...), so keyword tests in
// severity order cover the whole set without a 48-entry lookup table.
// The order is the specification: "Freezing fog" must reach the fog test
// before the freezing one, or it draws as sleet.
export function weatherIcon(condition, night) {
    const text = (condition || "").toLowerCase();
    if (text.indexOf("thunder") >= 0)
        return text.indexOf("rain") >= 0 || text.indexOf("snow") >= 0
            ? "\u{f067e}"
            : "\u{f0593}";
    if (text.indexOf("ice pellets") >= 0 || text.indexOf("hail") >= 0)
        return "\u{f0592}";
    if (text.indexOf("fog") >= 0)
        return "\u{f0591}";
    if (text.indexOf("mist") >= 0 || text.indexOf("haze") >= 0)
        return "\u{f0f30}";
    if (text.indexOf("sleet") >= 0 || text.indexOf("freezing") >= 0)
        return "\u{f067f}";
    if (text.indexOf("blizzard") >= 0 || text.indexOf("heavy snow") >= 0)
        return "\u{f0f36}";
    if (text.indexOf("snow") >= 0)
        return text.indexOf("patchy") >= 0 ? "\u{f0f35}" : "\u{f0598}";
    if (text.indexOf("torrential") >= 0 || text.indexOf("heavy rain") >= 0)
        return "\u{f0596}";
    if (text.indexOf("rain") >= 0 || text.indexOf("drizzle") >= 0
            || text.indexOf("shower") >= 0)
        return text.indexOf("patchy") >= 0 ? "\u{f0f33}" : "\u{f0597}";
    if (text.indexOf("partly") >= 0)
        return night ? "\u{f0f31}" : "\u{f0595}";
    if (text.indexOf("cloud") >= 0 || text.indexOf("overcast") >= 0)
        return "\u{f0590}";
    if (text.indexOf("sunny") >= 0)
        return "\u{f0599}";
    if (text.indexOf("clear") >= 0)
        return night ? "\u{f0594}" : "\u{f0599}";
    return "\u{f0f2f}";
}

export function weatherCelsius(temperature) {
    const match = /(-?\d+(?:\.\d+)?)/.exec(temperature);
    if (!match)
        return NaN;
    const value = parseFloat(match[1]);
    return /F/i.test(temperature) ? (value - 32) * 5 / 9 : value;
}

// Mild weather stays crisp white; cool and warm readings shift through
// pastel blue and amber/coral only when temperatures move away from comfort.
export function weatherColor(celsius) {
    if (isNaN(celsius))
        return "#f0f2f7";
    if (celsius <= 0)
        return "#6fa8e0";
    if (celsius < 6)
        return "#8cc8f2";
    if (celsius < 12)
        return "#8fd8e8";
    if (celsius <= 25)
        return "#f0f2f7";
    if (celsius < 30)
        return "#e8b87a";
    if (celsius < 35)
        return "#e89a8f";
    return "#e0788a";
}

export function loadColor(reading) {
    const percent = parseInt(reading, 10);
    if (isNaN(percent))
        return "#f0f2f7";
    if (percent >= 90)
        return "#e0788a";
    if (percent >= 70)
        return "#e8b87a";
    return "#f0f2f7";
}

// HDMI and USB endpoints are ALSA devices too, so they must be matched before
// the generic alsa_ test claims them as Built-in.
export function deviceKind(name) {
    const text = (name || "").toLowerCase();
    if (text.indexOf("bluez") !== -1)
        return "Bluetooth";
    if (text.indexOf("raop") !== -1)
        return "AirPlay";
    if (text.indexOf("hdmi") !== -1 || text.indexOf("displayport") !== -1)
        return "HDMI";
    if (text.indexOf("usb") !== -1)
        return "USB";
    if (text.indexOf("alsa_") !== -1)
        return "Built-in";
    return "Virtual";
}

// Rows are grouped so the laptop's own speaker and mic keep a stable position
// regardless of what is plugged in.
export const KIND_ORDER = ["Built-in", "USB", "HDMI", "Bluetooth", "AirPlay", "Virtual"];

export function kindRank(name) {
    const index = KIND_ORDER.indexOf(deviceKind(name));
    return index === -1 ? KIND_ORDER.length : index;
}

// /proc/stat's aggregate line is jiffies since boot:
//   cpu  user nice system idle iowait irq softirq steal guest guest_nice
// Only the first eight are summed: guest time is already counted inside user
// and nice, so adding the last two would double count a running VM. Idle is
// idle *plus* iowait - waiting on the disk is not CPU load, and counting it
// pinned the old readout near 40% on an idle machine.
export function cpuTimes(stat) {
    const match = /^cpu\s+(.+)$/m.exec(stat || "");
    return match ? jiffies(match[1]) : null;
}

function jiffies(columns) {
    const fields = columns.trim().split(/\s+/).slice(0, 8).map(Number);
    if (fields.length < 5 || fields.some(isNaN))
        return null;
    const total = fields.reduce(function (sum, value) { return sum + value; }, 0);
    return { busy: total - fields[3] - fields[4], total: total };
}

// The same for each online core, from the cpu0, cpu1, ... lines.
export function coreTimes(stat) {
    const cores = [];
    (stat || "").split("\n").forEach(function (line) {
        const match = /^cpu(\d+)\s+(.+)$/.exec(line);
        const times = match ? jiffies(match[2]) : null;
        if (times)
            cores.push({ id: Number(match[1]), busy: times.busy, total: times.total });
    });
    return cores;
}

// Busy share of the interval between two cpuTimes() readings. NaN until there
// are two readings to compare, and for a counter that did not move or went
// backwards (a suspend/resume can do either), so the bar keeps "--%" rather
// than inventing a number.
export function cpuPercent(previous, current) {
    if (!previous || !current)
        return NaN;
    const total = current.total - previous.total;
    if (total <= 0)
        return NaN;
    const busy = (current.busy - previous.busy) * 100 / total;
    return Math.round(Math.min(100, Math.max(0, busy)));
}

// Adds each core's load between two coreTimes() readings to its history,
// newest last, keeping `capacity` of them. Cores are matched by number, so
// one going offline drops out without shifting the others.
export function coreHistory(history, previous, current, capacity) {
    return current.map(function (core) {
        const sameCore = function (other) { return other.id === core.id; };
        const known = history.find(sameCore);
        const loads = known ? known.loads : [];
        const percent = cpuPercent(previous.find(sameCore), core);
        return { id: core.id, loads: isNaN(percent) ? loads : loads.concat(percent).slice(-capacity) };
    });
}

// A kernel CPU list such as "0-1,4" as numbers.
export function cpuList(text) {
    const cpus = [];
    (text || "").trim().split(",").forEach(function (range) {
        const match = /^(\d+)(?:-(\d+))?$/.exec(range);
        if (!match)
            return;
        const last = Number(match[2] === undefined ? match[1] : match[2]);
        for (let cpu = Number(match[1]); cpu <= last; cpu++)
            cpus.push(cpu);
    });
    return cpus;
}

// "P0" for a performance core, "E2" for an efficiency one, numbered as the
// kernel, btop and taskset do. Plain "0" where the cores are all alike.
export function coreLabel(id, performanceCpus) {
    if (performanceCpus.length === 0)
        return String(id);
    return (performanceCpus.indexOf(id) === -1 ? "E" : "P") + id;
}

// Points for a line graph of 0..100 loads. The newest sits on the right edge,
// so a history that is not full yet grows in from the right.
export function graphPoints(loads, capacity, width, height) {
    const step = width / (capacity - 1);
    return loads.map(function (load, index) {
        return { x: width - (loads.length - 1 - index) * step, y: height * (1 - load / 100) };
    });
}

// Available is MemAvailable plus GPUReclaim; used is the rest of MemTotal.
// MemAvailable already counts page cache and reclaimable slab as available,
// but not the GPU driver's buffer pool (GPUReclaim, xe/TTM), which the
// kernel shrinks under pressure just the same. On this Intel iGPU that pool
// sits around 1.9 GB, so without it the bar (and `free`) read ~4.3 GB used
// for ~2.4 GB of real use. Kernels without the GPUReclaim line fall back to
// plain MemAvailable. /proc/meminfo is in kB (KiB).
const MEM_TOTAL_RE = /^MemTotal:\s+(\d+)/m;
const MEM_AVAILABLE_RE = /^MemAvailable:\s+(\d+)/m;
const GPU_RECLAIM_RE = /^GPUReclaim:\s+(\d+)/m;

export function memoryUsage(meminfo) {
    const text = meminfo || "";
    function read(re) {
        const match = re.exec(text);
        return match ? Number(match[1]) : NaN;
    }
    const total = read(MEM_TOTAL_RE);
    const memAvailable = read(MEM_AVAILABLE_RE);
    if (!(total > 0) || isNaN(memAvailable))
        return null;
    const gpuReclaim = read(GPU_RECLAIM_RE);
    const available = Math.min(total, memAvailable + (isNaN(gpuReclaim) ? 0 : gpuReclaim));
    const used = Math.max(0, total - available);
    return {
        percent: Math.round(used * 100 / total),
        usedGiB: used / 1048576,
        availableGiB: available / 1048576,
        totalGiB: total / 1048576,
    };
}

// BlueZ reports Battery1.Percentage as 0-100 and Quickshell normalises it to
// 0-1; accepting both keeps a future change on either side from rendering
// "1%" for a full mouse.
export function batteryPercent(value) {
    const number = Number(value);
    if (!isFinite(number) || number < 0)
        return NaN;
    return Math.round(number <= 1 ? number * 100 : Math.min(number, 100));
}

// BlueZ's device Icon is a freedesktop icon name ("input-mouse",
// "audio-headset"); the bar wants a Nerd Font glyph like every other item.
// Prefix matches, because BlueZ appends nothing consistent after the class.
export function bluetoothDeviceIcon(icon) {
    const name = (icon || "").toLowerCase();
    if (name.indexOf("input-keyboard") === 0)
        return "\u{f030c}";
    if (name.indexOf("input-mouse") === 0 || name.indexOf("input-tablet") === 0)
        return "\u{f037d}";
    if (name.indexOf("input-gaming") === 0)
        return "\u{f0297}";
    if (name.indexOf("audio-headset") === 0 || name.indexOf("audio-headphones") === 0)
        return "\u{f02cb}";
    if (name.indexOf("audio") === 0)
        return "\u{f04c3}";
    if (name.indexOf("phone") === 0)
        return "\u{f011c}";
    if (name.indexOf("computer") === 0)
        return "\u{f0322}";
    return "\u{f00af}";
}

// Connected devices first, then by name, so the one in use is always the top
// row and the rest do not reshuffle as signal comes and goes.
export function compareBluetoothDevices(a, b) {
    if (!!a.connected !== !!b.connected)
        return a.connected ? -1 : 1;
    return (a.name || "").localeCompare(b.name || "");
}

// Which slot a StatusNotifierItem takes in the bar. nm-applet is dropped for the
// bar's own Wi-Fi item. blueman is dropped because quick settings draws Bluetooth
// natively and blueman-applet runs headless as BlueZ's pairing agent - the
// filter covers a session still running blueman-tray from before that change,
// which would otherwise show a second Bluetooth icon until the next login.
export function trayRole(id, title) {
    const identity = ((id || "") + " " + (title || "")).toLowerCase();
    if (identity.indexOf("networkmanager") !== -1 || identity.indexOf("nm-applet") !== -1)
        return "network";
    if (identity.indexOf("blueman") !== -1)
        return "bluetooth";
    return "other";
}

// Backlight level as brightnessctl reports it: the raw sysfs value over
// max_brightness, as a rounded percentage. NaN for anything unreadable, so
// the bar keeps its last reading rather than drawing a bogus one.
export function backlightPercent(brightness, maxBrightness) {
    const value = parseInt(brightness, 10);
    const max = parseInt(maxBrightness, 10);
    if (isNaN(value) || !(max > 0) || value < 0)
        return NaN;
    return Math.round(Math.min(value, max) * 100 / max);
}

// Whether an output name is the laptop's own panel (the kernel's DRM
// connector names for internal panels), which brightness.sh steers through
// the backlight; anything else is an external monitor reached over DDC/CI.
// No name at all (no focused monitor yet) counts as the panel.
export function isInternalOutput(name) {
    return !name || /^(eDP|LVDS|DSI)/.test(name);
}

// The level brightness.sh publishes for an external monitor: a line
// "<output> <percent>". NaN unless it is for the output asked about, so a
// stale line left by the other monitor is never shown as this one's level.
export function externalBrightness(levelText, output) {
    const fields = (levelText || "").trim().split(/\s+/);
    if (fields.length !== 2 || fields[0] !== output)
        return NaN;
    const percent = parseInt(fields[1], 10);
    if (isNaN(percent) || percent < 0 || percent > 100 || String(percent) !== fields[1])
        return NaN;
    return percent;
}

// `df -P -B1 /`: a header, then "fs size used available capacity mountpoint"
// in bytes. The percentage is used / (used + available), which is how df
// computes Capacity -- on btrfs size != used + available (metadata, reserved
// space), so dividing by size would under-read. Null for anything unparsable.
export function diskUsage(dfOutput) {
    const lines = (dfOutput || "").trim().split("\n");
    if (lines.length < 2)
        return null;
    const fields = lines[lines.length - 1].trim().split(/\s+/);
    if (fields.length < 6)
        return null;
    const size = Number(fields[1]), used = Number(fields[2]), available = Number(fields[3]);
    if (!(size > 0) || isNaN(used) || isNaN(available) || used + available <= 0)
        return null;
    return {
        percent: Math.round(used * 100 / (used + available)),
        availableGiB: available / 1073741824,
        totalGiB: size / 1073741824,
    };
}

// Free space for the bar: one decimal under 10 GiB, where it matters,
// whole GiB above, and TiB once a disk has that much.
export function formatGiB(gib) {
    if (!isFinite(gib) || gib < 0)
        return "--";
    if (gib >= 1024)
        return (gib / 1024).toFixed(1) + "T";
    if (gib < 10)
        return gib.toFixed(1) + "G";
    return Math.round(gib) + "G";
}

// "42%" -> 0.42, clamped to [0, 1]; the bar's readouts are strings, the
// System Monitor cards want a fraction. Anything unparsable ("--%") reads as 0.
export function fraction(percentText) {
    const value = parseFloat(percentText);
    if (!isFinite(value)) return 0;
    return Math.min(1, Math.max(0, value / 100));
}

// --- Theme (Theme.qml) ---

// The hand-tuned dark Liquid Glass palette exposed by Theme.qml.
export const THEME_DEFAULTS = {
    accent: '#8cc8f2',
    accentAlt: '#8fd6b8',
    onAccent: '#0b0c10',
    text: '#f0f2f7',
    textMuted: '#aeb4c3',
    textDim: '#6c7282',
    textDisabled: '#52566a',
    bar: '#520c0f18',
    menu: '#b8111520',
    good: '#8fd6b8',
    warn: '#e8b87a',
    bad: '#e0788a',
};

// --- macOS 27 Liquid Glass intensity (Theme.qml, QuickSettings.qml, glass-state.mjs) ---

// Balanced macOS 27 Liquid Glass default: crisp obsidian translucency and
// 2-pass kawase blur that stays light on the integrated GPU.
export const GLASS_DEFAULT_INTENSITY = 0.42;

export const GLASS_PRESETS = [
    { label: 'Frosted', value: 0.0 },
    { label: 'Balanced', value: 0.42 },
    { label: 'Liquid', value: 0.65 },
    { label: 'Crystal', value: 0.95 },
];

export function clampGlassIntensity(value) {
    const num = Number(value);
    if (!isFinite(num))
        return GLASS_DEFAULT_INTENSITY;
    return Math.round(Math.min(1, Math.max(0, num)) * 100) / 100;
}

export function parseGlassState(text) {
    let parsed;
    try {
        parsed = JSON.parse(text);
    } catch (error) {
        return GLASS_DEFAULT_INTENSITY;
    }
    if (!parsed || typeof parsed !== 'object' || typeof parsed.intensity !== 'number')
        return GLASS_DEFAULT_INTENSITY;
    return clampGlassIntensity(parsed.intensity);
}

export function glassLabel(intensity) {
    const t = clampGlassIntensity(intensity);
    if (t < 0.25) return 'Frosted';
    if (t < 0.50) return 'Balanced';
    if (t < 0.82) return 'Liquid';
    return 'Crystal';
}

function hexByte(fraction) {
    const clamped = Math.round(Math.min(1, Math.max(0, fraction)) * 255);
    return clamped.toString(16).padStart(2, '0');
}

// Replace or attach an alpha byte on a #rrggbb or #aarrggbb colour string,
// returning QML-ready #aarrggbb.
export function colorWithAlpha(hex, alpha) {
    const value = String(hex || '');
    const rgb = value.length === 9 ? value.slice(3) : value.length === 7 ? value.slice(1) : '111520';
    return '#' + hexByte(alpha) + rgb.toLowerCase();
}

function glassLerp(a, b, t) {
    return a + (b - a) * t;
}

function roundTo(value, decimals) {
    const factor = Math.pow(10, decimals);
    return Math.round(value * factor) / factor;
}

// Maps the 0..1 Liquid Glass slider onto Quickshell surface tokens and
// Hyprland's battle-tested `kawase` blur parameters (2 passes through Liquid,
// stepping up to 3 passes only at Crystal >= 0.80).
//   0.00 = Frosted  (high-contrast Reduce-Transparency style)
//   0.42 = Balanced (default: sleek obsidian glass, 2 passes for lean iGPU use)
//   0.65 = Liquid   (deeper translucency & higher vibrancy)
//   1.00 = Crystal  (maximum translucency & 3-pass blur)
export function glassMetrics(intensity) {
    const t = clampGlassIntensity(intensity);
    return {
        intensity: t,
        label: glassLabel(t),
        // Quickshell surface & subtle specular highlight opacities
        barAlpha: roundTo(glassLerp(0.84, 0.28, t), 2),
        menuAlpha: roundTo(glassLerp(0.94, 0.56, t), 2),
        cardAlpha: roundTo(glassLerp(0.05, 0.09, t), 2),
        cardHoverAlpha: roundTo(glassLerp(0.11, 0.17, t), 2),
        borderAlpha: roundTo(glassLerp(0.10, 0.20, t), 2),
        innerRimAlpha: roundTo(glassLerp(0.05, 0.11, t), 2),
        specTopAlpha: roundTo(glassLerp(0.02, 0.08, t), 2),
        specMidAlpha: roundTo(glassLerp(0.00, 0.02, t), 2),
        specBottomAlpha: roundTo(glassLerp(0.00, 0.03, t), 2),
        highlightAlpha: roundTo(glassLerp(0.06, 0.20, t), 2),
        highlightPeakAlpha: roundTo(glassLerp(0.10, 0.34, t), 2),
        // Hyprland Kawase blur parameters
        blurSize: Math.round(glassLerp(9, 6, t)),
        blurPasses: t >= 0.80 ? 3 : 2,
        vibrancy: roundTo(glassLerp(0.12, 0.34, t), 2),
    };
}

// Single-line Hyprland 0.57 Lua expression valid for both `hyprctl eval` and
// ~/.local/state/initd/glass.lua sourced from hyprland.lua.
export function renderGlassLua(intensity) {
    const m = glassMetrics(intensity);
    return 'hl.config({ decoration = { blur = {'
        + ' variant = "kawase"'
        + ', size = ' + m.blurSize
        + ', passes = ' + m.blurPasses
        + ', vibrancy = ' + m.vibrancy
        + ' } } })';
}

// --- Window switcher (AltTab.qml) ---

// The windows the switcher offers, most recently used first: Hyprland's
// toplevels (each with its last `clients` JSON as lastIpcObject) that are
// mapped and not hidden, ordered by focusHistoryID (0 = focused most
// recently), with the active window pinned first in case the history IDs
// are a beat behind the last focus change. Toplevels without IPC data yet
// are left out rather than guessed at.
export function switcherOrder(toplevels, active) {
    const ipcOf = toplevel => toplevel.lastIpcObject || null;
    const usable = (toplevels || []).filter(toplevel => {
        const ipc = ipcOf(toplevel);
        return ipc && ipc.address && ipc.mapped !== false && ipc.hidden !== true;
    });
    const rank = toplevel => {
        if (active && toplevel === active)
            return -1;
        const id = Number(ipcOf(toplevel).focusHistoryID);
        return Number.isFinite(id) ? id : Number.MAX_SAFE_INTEGER;
    };
    return usable.sort((a, b) => rank(a) - rank(b));
}

// The selection after a Tab (step 1) or Shift+Tab (step -1), wrapping at
// both ends.
export function switcherStep(index, step, count) {
    if (!(count > 0))
        return 0;
    return (((index + step) % count) + count) % count;
}

// --- Notifications (Notifications.qml) ---

// How long a banner stays up, in ms. `expireTimeout` is the app's request,
// also in ms: Quickshell's docs say seconds, but it passes the D-Bus value on
// unchanged (<= 0: "server default"). Critical ones stay until dismissed (0 =
// no timer); everything else gets the request clamped to 2-8 s, or 3 s by
// default, so no app can pin a banner. Short on purpose: the Notification
// Center keeps what a banner only glances at.
export function bannerTimeout(expireTimeout, critical) {
    if (critical)
        return 0;
    const requested = Number(expireTimeout);
    if (!(requested > 0))
        return 3000;
    return Math.min(8000, Math.max(2000, requested));
}

// Where an incoming notification goes: `banner` pops it up, `keep` tracks it
// at all. Critical ones always pop up; the rest do unless Do Not Disturb is on
// or the Notification Center is open, which lists them itself. Transient ones
// never enter the history, so one nobody would see is not kept.
export function notificationRoute(critical, transient, doNotDisturb, centerOpen) {
    const banner = critical || (!doNotDisturb && !centerOpen);
    return { banner: banner, keep: banner || centerOpen || !transient };
}

// At most `limit` banners, dropping the oldest first. Critical ones stay until
// dismissed, so they give way only to each other.
export function trimBanners(banners, limit, isCritical) {
    const kept = banners.slice();
    while (kept.length > limit) {
        const oldest = kept.findIndex(n => !isCritical(n));
        kept.splice(oldest === -1 ? 0 : oldest, 1);
    }
    return kept;
}

// --- Wi-Fi dropdown (WifiMenu.qml) ---

// Signal strength as a 0..1 fraction; Quickshell reports 0..1, but a 0..100
// reading is accepted too so a backend change cannot max out or zero the icon.
export function signalFraction(strength) {
    const value = Number(strength);
    if (!isFinite(value) || value <= 0)
        return 0;
    return Math.min(1, value > 1 ? value / 100 : value);
}

// The networks to list: one row per name (several access points broadcast the
// same network; the strongest stands for it), hidden/unnamed ones dropped,
// connected first, then saved, then by signal.
export function wifiNetworkList(networks) {
    const best = {};
    for (let i = 0; i < (networks || []).length; i++) {
        const n = networks[i];
        if (!n || !n.name)
            continue;
        const current = best[n.name];
        const rank = (x) => (x.connected ? 2 : 0) + signalFraction(x.signalStrength);
        if (!current || rank(n) > rank(current))
            best[n.name] = n;
    }
    return Object.keys(best).map((name) => best[name]).sort((a, b) => {
        if (!!a.connected !== !!b.connected) return a.connected ? -1 : 1;
        if (!!a.known !== !!b.known) return a.known ? -1 : 1;
        return signalFraction(b.signalStrength) - signalFraction(a.signalStrength);
    });
}

// --- Docker dropdown (DockerMenu.qml) ---

// Shorten an image reference for a narrow dropdown row: drop digest suffixes
// and well-known/host registry prefixes while keeping the repo and tag.
export function formatDockerImage(image) {
    let text = (image || "").trim();
    if (!text)
        return "";
    const digest = text.indexOf("@");
    if (digest !== -1)
        text = text.slice(0, digest);
    const parts = text.split("/");
    if (parts.length > 1 && (parts[0].indexOf(".") !== -1 || parts[0].indexOf(":") !== -1 || parts[0] === "localhost"))
        parts.shift();
    if (parts.length === 2 && parts[0] === "library")
        parts.shift();
    return parts.join("/");
}

// Compact `docker ps` Status text ("Up 2 hours (healthy)" -> "Up 2h · healthy").
export function formatDockerStatus(status) {
    let text = (status || "").trim();
    if (!text)
        return "";
    let health = "";
    const paren = /\s*\(([^)]+)\)\s*$/.exec(text);
    if (paren) {
        health = paren[1].trim();
        text = text.slice(0, paren.index).trim();
    }
    text = text
        .replace(/Less than a second/i, "<1s")
        .replace(/About a minute/i, "1m")
        .replace(/About an hour/i, "1h")
        .replace(/(\d+)\s+seconds?/i, "$1s")
        .replace(/(\d+)\s+minutes?/i, "$1m")
        .replace(/(\d+)\s+hours?/i, "$1h")
        .replace(/(\d+)\s+days?/i, "$1d")
        .replace(/(\d+)\s+weeks?/i, "$1w")
        .replace(/(\d+)\s+months?/i, "$1mo");
    return health ? text + "  \u00b7  " + health : text;
}

// Parse tab-separated `docker ps --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}'`
// rows, sorted by container name so the list stays in a stable order.
export function parseDockerContainers(output) {
    const lines = (output || "").split("\n");
    const list = [];
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i].trim();
        if (!line)
            continue;
        const fields = line.split("\t");
        if (fields.length < 2 || !fields[0] || !fields[1])
            continue;
        const image = fields.length > 2 ? fields[2] : "";
        const status = fields.length > 3 ? fields[3] : "";
        list.push({
            id: fields[0],
            name: fields[1],
            image: image,
            shortImage: formatDockerImage(image),
            status: status,
            compactStatus: formatDockerStatus(status),
        });
    }
    return list.sort(function (a, b) {
        return a.name.localeCompare(b.name);
    });
}

// --- Weather dropdown (WeatherMenu.qml) ---

// Parse `wttr.in/?format=%l|%C|%t|%f|%w|%h|%p|%S|%s` into structured fields.
export function parseWeatherDetails(output) {
    const fields = (output || "").trim().split("|");
    if (fields.length < 3 || !fields[1].trim())
        return null;
    const take = function (index) {
        return index < fields.length ? fields[index].trim() : "";
    };
    return {
        location: take(0),
        condition: take(1),
        temp: take(2),
        feelsLike: take(3),
        wind: take(4),
        humidity: take(5),
        precip: take(6),
        sunrise: take(7),
        sunset: take(8),
    };
}

// ISO-8601 week number (1..53) for the calendar popup footer.
export function isoWeekNumber(date) {
    if (!date || isNaN(date.getTime()))
        return 0;
    const d = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()));
    const day = d.getUTCDay() || 7;
    d.setUTCDate(d.getUTCDate() + 4 - day);
    const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1));
    return Math.ceil((((d - yearStart) / 86400000) + 1) / 7);
}

// --- System monitor dropdown (SystemMonitorMenu.qml) ---

// Format `/proc/uptime` leading seconds ("12345.67 89012.34") -> "3h 25m".
export function formatUptime(procUptime) {
    const seconds = parseFloat((procUptime || "").trim().split(/\s+/)[0]);
    if (!isFinite(seconds) || seconds < 0)
        return "";
    const totalMinutes = Math.floor(seconds / 60);
    const days = Math.floor(totalMinutes / 1440);
    const hours = Math.floor((totalMinutes % 1440) / 60);
    const minutes = totalMinutes % 60;
    if (days > 0)
        return days + "d " + hours + "h";
    if (hours > 0)
        return hours + "h " + minutes + "m";
    return Math.max(1, minutes) + "m";
}

// `top -b -n 2` prints two rounds. The first shows each process's average since
// it started, as `ps` does, so a process that has just become busy looks idle;
// the second is what happened between the two. 100% is one whole core.
export function parseTop(output) {
    const round = (output || "").split(/^top - /m).pop().split("\n");
    const header = round.findIndex(function (line) { return /^\s*PID\s/.test(line); });
    if (header === -1)
        return [];
    const columns = round[header].trim().split(/\s+/);
    const pid = columns.indexOf("PID"), cpu = columns.indexOf("%CPU");
    const mem = columns.indexOf("%MEM"), name = columns.indexOf("COMMAND");
    if (cpu === -1 || mem === -1 || name === -1)
        return [];
    return round.slice(header + 1).map(function (line) {
        const fields = line.trim().split(/\s+/);
        return {
            pid: Number(fields[pid]),
            cpu: parseFloat(fields[cpu]),
            mem: parseFloat(fields[mem]),
            // The command is the last column and may contain spaces.
            name: fields.slice(name).join(" "),
        };
    }).filter(function (row) {
        return row.pid > 0 && !isNaN(row.cpu) && !isNaN(row.mem) && row.name && row.name !== "top";
    });
}

// The busiest `limit` rows by "cpu" or "mem", the other one breaking ties.
export function topProcesses(rows, sortBy, limit) {
    const other = sortBy === "mem" ? "cpu" : "mem";
    return rows.slice().sort(function (a, b) {
        return b[sortBy] - a[sortBy] || b[other] - a[other];
    }).slice(0, limit);
}

// --- Spotlight app launcher (Launcher.qml) ---

// Subsequence score for fuzzy matching: returns -1 if `needle` is not a
// subsequence of `haystack`, otherwise a positive score favouring tighter runs
// and word-boundary hits.
function fuzzyScore(haystack, needle) {
    let hi = 0;
    let score = 0;
    let consecutive = 0;
    for (let ni = 0; ni < needle.length; ni++) {
        const ch = needle.charAt(ni);
        const found = haystack.indexOf(ch, hi);
        if (found === -1)
            return -1;
        if (found === hi) {
            consecutive++;
            score += 12 + consecutive * 4;
        } else {
            consecutive = 0;
            score += 6;
        }
        if (found === 0 || /[\s._-]/.test(haystack.charAt(found - 1)))
            score += 15;
        hi = found + 1;
    }
    return score - Math.min(40, haystack.length - needle.length);
}

function appMatchScore(entry, query) {
    const name = (entry.name || "").toLowerCase();
    if (name === query)
        return 1000;
    if (name.indexOf(query) === 0)
        return 850 - Math.min(50, name.length - query.length);
    const wordIdx = name.indexOf(" " + query);
    if (wordIdx !== -1)
        return 700 - Math.min(50, wordIdx);
    const subIdx = name.indexOf(query);
    if (subIdx !== -1)
        return 550 - Math.min(50, subIdx);
    const fuzzy = fuzzyScore(name, query);
    if (fuzzy >= 0)
        return 350 + Math.max(0, Math.min(150, fuzzy));

    const generic = (entry.genericName || "").toLowerCase();
    const id = (entry.id || "").toLowerCase();
    const keywords = Array.isArray(entry.keywords)
        ? entry.keywords.join(" ").toLowerCase()
        : String(entry.keywords || "").toLowerCase();
    if (generic.indexOf(query) !== -1 || keywords.indexOf(query) !== -1 || id.indexOf(query) !== -1)
        return 250;
    const comment = (entry.comment || "").toLowerCase();
    if (comment.indexOf(query) !== -1)
        return 150;
    return -1;
}

// Filter and rank DesktopEntries for the Spotlight launcher: skip noDisplay
// entries, dedupe by id, sort alphabetically when empty, or rank by match
// quality when searching.
export function filterApplications(entries, query, limit) {
    const max = limit > 0 ? limit : 40;
    const needle = (query || "").trim().toLowerCase();
    const seen = {};
    const scored = [];
    const list = entries || [];
    for (let i = 0; i < list.length; i++) {
        const entry = list[i];
        if (!entry || !entry.name || entry.noDisplay === true)
            continue;
        const key = String(entry.id || entry.name).toLowerCase();
        if (seen[key])
            continue;
        seen[key] = true;
        if (needle === "") {
            scored.push({ entry: entry, score: 0 });
        } else {
            const score = appMatchScore(entry, needle);
            if (score >= 0)
                scored.push({ entry: entry, score: score });
        }
    }
    scored.sort(function (a, b) {
        if (b.score !== a.score)
            return b.score - a.score;
        return (a.entry.name || "").localeCompare(b.entry.name || "");
    });
    const out = [];
    const count = Math.min(max, scored.length);
    for (let i = 0; i < count; i++)
        out.push(scored[i].entry);
    return out;
}

// --- Shared Audio device presentation (shell.qml, AudioMenu.qml, QuickSettings.qml) ---

const ALSA_PORT_RE = /__(.+?)__/;

// Look up the ALSA port entry emitted by audio-ports.mjs for a PipeWire node name.
export function audioPortInfo(nodeName, ports) {
    if (!ports)
        return null;
    const match = ALSA_PORT_RE.exec(nodeName || "");
    if (!match)
        return null;
    return ports[match[1]] || null;
}

// Unlisted nodes (Bluetooth, AirPlay, virtual, unknown availability) fail open.
export function audioDeviceAttached(nodeName, ports) {
    const port = audioPortInfo(nodeName, ports);
    return port ? !!port.attached : true;
}

// Prefer the attached display's EDID/ELD product name, then PipeWire nickname,
// then description, then raw node name.
export function audioDeviceLabel(node, ports) {
    if (!node)
        return "Unknown";
    const port = audioPortInfo(node.name, ports);
    if (port && port.name)
        return port.name;
    return node.nickname || node.description || node.name || "Unknown";
}

export function audioDeviceIcon(nodeName, isOutput) {
    switch (deviceKind(nodeName)) {
    case "Bluetooth":
        return "\u{f00af}";
    case "AirPlay":
        return "\u{f0119}";
    case "HDMI":
        return "\u{f07e1}";
    case "USB":
        return "\u{f0533}";
    case "Virtual":
        return "\u{f062e}";
    default:
        return isOutput ? "\u{f04c3}" : "\u{f036c}";
    }
}

// Filter PipeWire nodes to attached non-stream endpoints matching `wantedFlag`,
// keeping the active default even if its port briefly reports empty, then sort
// by kindRank -> label so Built-in stays pinned at the top.
export function audioEndpoints(nodes, wantedFlag, defaultId, ports) {
    const result = [];
    const list = nodes || [];
    for (let i = 0; i < list.length; i++) {
        const node = list[i];
        if (!node || node.isStream || (node.type & wantedFlag) !== wantedFlag)
            continue;
        const isDefault = defaultId !== null && defaultId !== undefined && node.id === defaultId;
        if (!audioDeviceAttached(node.name, ports) && !isDefault)
            continue;
        result.push(node);
    }
    return result.sort(function (a, b) {
        const rank = kindRank(a.name) - kindRank(b.name);
        if (rank !== 0)
            return rank;
        return audioDeviceLabel(a, ports).localeCompare(audioDeviceLabel(b, ports));
    });
}

// --- Control Center & Bar progressive disclosure ---

// Subtitle for the Control Center Bluetooth tile: show the connected device
// name when one is active, a count when several are, or On/Off/Unavailable.
export function bluetoothSummary(hasAdapter, enabled, devices) {
    if (!hasAdapter)
        return "Unavailable";
    if (!enabled)
        return "Off";
    const connected = [];
    const list = devices || [];
    for (let i = 0; i < list.length; i++) {
        if (list[i] && list[i].connected)
            connected.push(list[i]);
    }
    if (connected.length === 1)
        return connected[0].name || connected[0].address || "1 connected";
    if (connected.length > 1)
        return connected.length + " connected";
    return "On";
}

// Keep the bar calm while disk space is plentiful; surface Disk inline once
// usage hits 75% (it always stays visible in the System Monitor dropdown).
export function shouldShowDiskOnBar(percentReading) {
    const percent = parseInt(percentReading, 10);
    return !isNaN(percent) && percent >= 75;
}
