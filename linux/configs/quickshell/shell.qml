//@ pragma UseQApplication

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower
import Quickshell.Wayland
// Pure presentation logic, shared with AudioMenu.qml and covered by
// tests/linux/bar-logic.test.mjs.
import "bar-logic.mjs" as BarLogic

ShellRoot {
    id: root

    property bool barVisible: true
    property string cpuText: "--%"
    property string cpuTooltip: "CPU usage unavailable"
    property string memoryText: "--G"
    property string memoryPercent: "--%"
    property string memoryTooltip: "Memory usage unavailable"
    property string diskText: "--"
    property string diskPercent: "--%"
    property string diskTooltip: "Disk usage unavailable"
    property string dockerText: "0"
    property string weatherTemp: "--"
    property string weatherCondition: "Unavailable"
    property string weatherSunrise: ""
    property string weatherSunset: ""
    // Brightness of the focused monitor: the panel's backlight from sysfs, an
    // external monitor's DDC level from the file brightness.sh publishes.
    property string backlightText: "--%"
    property real backlightValue: 0
    property bool brightnessFromKeys: false
    readonly property string focusedOutput: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    readonly property bool focusedIsPanel: BarLogic.isInternalOutput(focusedOutput)
    onFocusedOutputChanged: refreshBrightnessSource()
    readonly property var clockDate: clock.date

    // Quick settings (QuickSettings.qml), created only while open.
    property bool panelOpen: false
    // When the sheet last closed: a click on the bar button first clears the
    // sheet's focus grab (closing it), and must not then reopen it.
    property real panelClosedAt: 0
    onPanelOpenChanged: {
        if (!panelOpen)
            panelClosedAt = Date.now();
        // The slider is about to show; an external monitor's level may have
        // moved on its own OSD since it was last asked, so ask once.
        else if (!focusedIsPanel)
            start(brightnessRefreshProcess);
    }
    // Inhibits idle (no auto-lock or screen-off) through every bar window.
    property bool keepAwake: false
    // Workspace overview (Overview.qml), created only while open.
    property bool overviewOpen: false
    // Spotlight app launcher (Launcher.qml), created only while open.
    property bool launcherOpen: false

    // Window switcher (AltTab.qml) on Alt+Tab. The list is the open windows
    // in most-recently-used order, taken once when the row opens so it does
    // not reshuffle under the selection. Every press moves the selection, and
    // the focus follows 150 ms after the last press (switcherFocus): one
    // Alt+Tab is the previous window, a second Tab while the row is up is
    // the one before that, and so on, wrapping. The
    // row closes 0.6 s after the last press (switcherHide: long enough for the next Tab of a run, short enough to be gone when you stop), and with it the
    // snapshot, so the next Alt+Tab starts from the new order. There is no
    // "release Alt to commit": Hyprland suppresses a bare Alt release bind
    // once Alt+Tab has fired (src/keybinds/Manager.cpp, suppressSubChords),
    // so a release can never be observed from a bind.
    property bool switcherOpen: false
    property int switcherIndex: 0
    property var switcherWindows: []

    function altTab(step) {
        if (!switcherOpen) {
            const windows = BarLogic.switcherOrder(Hyprland.toplevels.values, Hyprland.activeToplevel);
            if (windows.length < 2) {
                // A window opened since the last refresh has no IPC data yet
                // (Quickshell fills lastIpcObject only on refreshToplevels),
                // so it was filtered out. Refresh and retry this one press.
                Hyprland.refreshToplevels();
                switcherRetry.step = step;
                switcherRetry.restart();
                return;
            }
            switcherWindows = windows;
            switcherIndex = 0;
            switcherOpen = true;
        }
        switcherIndex = BarLogic.switcherStep(switcherIndex, step, switcherWindows.length);
        // The selection moves at once; the focus follows 150 ms after the
        // last press, so a run of Tabs lands on one window instead of
        // hopping through each one on the way.
        switcherFocus.restart();
        switcherHide.restart();
    }

    Timer {
        id: switcherFocus
        interval: 85
        onTriggered: root.focusSwitcherSelection()
    }

    Timer {
        id: switcherRetry
        property int step: 1
        interval: 120
        onTriggered: {
            if (BarLogic.switcherOrder(Hyprland.toplevels.values, Hyprland.activeToplevel).length >= 2)
                root.altTab(step);
        }
    }

    // Keep every window's IPC data (geometry, focus history) current: once
    // at startup (Quickshell lists toplevels without it until asked), then
    // as windows come and go, so the switcher's first press already knows
    // every window. Open and close are rare; one query each.
    Component.onCompleted: {
        Hyprland.refreshToplevels();
        refreshAudioPorts();
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "openwindow" || event.name === "closewindow")
                Hyprland.refreshToplevels();
        }
    }

    function focusSwitcherSelection() {
        const chosen = switcherWindows[switcherIndex];
        const ipc = chosen ? chosen.lastIpcObject : null;
        if (ipc && ipc.address) {
            Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + ipc.address + "\" })");
            Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\" })");
        }
    }

    // A click on a card: select and focus it, and close at once.
    function altTabCommit() {
        if (!switcherOpen)
            return;
        switcherFocus.stop();
        focusSwitcherSelection();
        altTabCancel();
    }

    function altTabCancel() {
        // A cancel while a focus is pending (the backdrop clicked, or the
        // row timing out right after a press) still lands the selection.
        if (switcherFocus.running) {
            switcherFocus.stop();
            focusSwitcherSelection();
        }
        switcherHide.stop();
        switcherOpen = false;
        switcherWindows = [];
        // Geometry and focus history current for the next open.
        Hyprland.refreshToplevels();
    }

    Timer {
        id: switcherHide
        interval: 480
        onTriggered: root.altTabCancel()
    }

    function togglePanel() {
        if (!panelOpen && Date.now() - panelClosedAt < 300)
            return;
        panelOpen = !panelOpen;
    }

    // The tile flips at once; the toggle script's refreshNightLight ping then
    // confirms the real state, or puts the tile back if the switch failed. A
    // click while the switch is still running is ignored rather than queued.
    function toggleNightLight() {
        if (nightLightToggleProcess.running)
            return;
        nightLightOn = !nightLightOn;
        start(nightLightToggleProcess);
    }

    // The brightness slider fires on every pixel of a drag; run brightness.sh
    // one at a time and always finish on the latest value. `set` does not
    // ping refreshBrightness (only the keys do), so the slider never raises
    // the indicator; the exit handler reloads the level instead.
    property int brightnessPending: -1
    function setBrightness(fraction) {
        brightnessPending = Math.round(Math.max(0.02, Math.min(1, fraction)) * 100);
        backlightValue = brightnessPending / 100;
        if (!brightnessProcess.running) {
            brightnessProcess.command = [Quickshell.env("HOME") + "/.config/brightness.sh", "set", String(brightnessPending)];
            brightnessPending = -1;
            brightnessProcess.running = true;
        }
    }

    // macOS 27 Liquid Glass intensity slider: updates Theme.glassIntensity
    // immediately at 120 Hz for every Quickshell surface, and serializes
    // persistence + live Hyprland blur updates through one
    // worker process at a time so dragging stays buttery smooth.
    property real glassPending: -1
    function setGlassIntensity(fraction) {
        const clamped = BarLogic.clampGlassIntensity(fraction);
        Theme.glassIntensity = clamped;
        glassPending = clamped;
        if (!glassProcess.running) {
            glassProcess.command = [
                "node",
                Quickshell.env("HOME") + "/.config/quickshell/glass-state.mjs",
                "set",
                String(glassPending),
            ];
            glassPending = -1;
            glassProcess.running = true;
        }
    }

    function cycleGlassPreset() {
        const presets = [0.0, 0.42, 0.65, 0.95];
        const current = Theme.glassIntensity;
        for (let i = 0; i < presets.length; i++) {
            if (presets[i] > current + 0.08) {
                setGlassIntensity(presets[i]);
                return;
            }
        }
        setGlassIntensity(presets[0]);
    }

    // Re-read the focused monitor's level from its source: the sysfs file for
    // the panel; for an external monitor, ask brightness.sh to query it over
    // DDC and publish (one ~0.4 s process, only on a focus change or when the
    // quick settings open -- the keys and the slider publish as they write).
    function refreshBrightnessSource() {
        brightnessFromKeys = false;
        if (focusedIsPanel)
            backlightFile.reload();
        else
            start(brightnessRefreshProcess);
    }

    function reloadBrightness() {
        if (focusedIsPanel)
            backlightFile.reload();
        else
            brightnessLevelFile.reload();
    }
    property bool nightLightOn: false
    // Straight off NetworkManager's D-Bus signals, so the bar's Wi-Fi item flips
    // the moment the link does -- this used to be `nmcli device status` every 3s.
    // nm-applet stays, headless, as NetworkManager's secret agent: the Wi-Fi
    // password and VPN prompts are its dialogs.
    readonly property var wifiDevice: Networking.devices.values.find(d => d.type === DeviceType.Wifi) || null
    readonly property var wifiNetwork: wifiDevice
        ? wifiDevice.networks.values.find(n => n.connected) || null : null

    function wifiTooltip() {
        const status = !Networking.wifiEnabled ? "Off"
            : !wifiNetwork ? "Not connected"
            : wifiNetwork.name + "\nSignal: "
                + Math.round(BarLogic.signalFraction(wifiNetwork.signalStrength) * 100) + "%";
        return status + "\nClick to pick a network";
    }
    // Last /proc/stat reading; CPU load is the delta to the next one.
    property var cpuSample: null
    // The same per core, with the last minute kept for the System Monitor
    // dropdown's graphs. It costs no extra read: the cores are in the same file.
    readonly property int coreHistoryLength: 20
    property var coreSample: []
    property var coreLoads: []
    // Empty when the cores are all alike.
    property var performanceCpus: []
    property var sink: Pipewire.defaultAudioSink
    property var source: Pipewire.defaultAudioSource
    // Active MPRIS player for the auto-hiding center Now Playing island.
    readonly property var playingMedia: {
        const players = Mpris.players.values;
        for (let i = 0; i < players.length; i++)
            if (players[i].isPlaying && players[i].trackTitle)
                return players[i];
        return null;
    }

    // On-screen indicator (Osd.qml). It exists only while osdShown; each
    // change restarts the 1.5 s hide timer. osdReady holds it back for the
    // first seconds, when PipeWire and the backlight report their initial
    // levels and would otherwise flash it at every login and bar restart.
    property bool osdReady: false
    property bool osdShown: false
    property string osdKind: "volume"
    property real osdValue: 0
    property bool osdMuted: false

    property var quickSettingsButtons: ({})
    // Where the indicator's right edge goes: centred under the focused
    // screen's quick settings button, measured when it opens (the bar is
    // right-anchored, so the button barely moves while it is up).
    property real osdRightMargin: 10

    function placeOsd() {
        const screen = focusedScreen();
        const button = screen ? quickSettingsButtons[screen.name] : null;
        if (!button || !screen) {
            osdRightMargin = 10;
            return;
        }
        // The bar window starts 10px in from the screen's left edge.
        const center = 10 + button.mapToItem(null, button.width / 2, 0).x;
        osdRightMargin = Math.max(10, screen.width - center - 160);
    }

    function showOsd(kind, value, muted) {
        // Not while quick settings is open: its sliders show the level.
        if (!osdReady || panelOpen)
            return;
        osdKind = kind;
        osdValue = value;
        osdMuted = muted;
        if (!osdShown)
            placeOsd();
        osdShown = true;
        osdHide.restart();
    }

    // The Quickshell screen Hyprland has focused, so the indicator appears
    // where you are looking.
    function focusedScreen() {
        const monitor = Hyprland.focusedMonitor;
        const screens = Quickshell.screens;
        for (let i = 0; i < screens.length; i++)
            if (monitor && screens[i].name === monitor.name)
                return screens[i];
        return screens.length > 0 ? screens[0] : null;
    }

    function start(process) {
        if (!process.running)
            process.running = true;
    }

    // Both readouts come from FileView reads of /proc rather than a shell
    // pipeline: the old `top -bn1 | awk; free | awk` was five processes every
    // 3s, and top alone spends ~200ms sampling. The arithmetic lives in
    // bar-logic.mjs, where it is tested.
    function updateCpu(stat) {
        const sample = BarLogic.cpuTimes(stat);
        const percent = BarLogic.cpuPercent(cpuSample, sample);
        if (sample) {
            cpuSample = sample;
            const cores = BarLogic.coreTimes(stat);
            coreLoads = BarLogic.coreHistory(coreLoads, coreSample, cores, coreHistoryLength);
            coreSample = cores;
        }
        if (isNaN(percent))
            return;
        cpuText = percent + "%";
        cpuTooltip = "CPU usage: " + percent + "%";
    }

    function updateMemory(meminfo) {
        const usage = BarLogic.memoryUsage(meminfo);
        if (!usage)
            return;
        const used = usage.usedGiB.toFixed(1);
        const available = usage.availableGiB.toFixed(1);
        // Used only. "Used" already excludes page cache and the GPU driver's
        // buffer pool; the tooltip carries available and total.
        memoryText = used + "G";
        memoryPercent = usage.percent + "%";
        memoryTooltip = "Used: " + used + " GiB (" + usage.percent + "%)"
            + "\nAvailable: " + available + " GiB"
            + "\nTotal: " + usage.totalGiB.toFixed(1) + " GiB"
            + "\nCache and GPU buffer pools count as available:"
            + "\nthe kernel frees them on demand.";
    }

    function refreshWeather() {
        start(weatherProcess);
    }

    function refreshDocker() {
        dockerPidFile.reload();
    }

    // wttr.in hands back "HH:MM:SS" (and sometimes "HH:MM:SS AM"); both reduce
    // to minutes-since-midnight so day/night is a plain numeric compare.
    function weatherIsNight() {
        const now = new Date();
        return BarLogic.isNight(weatherSunrise, weatherSunset,
            now.getHours() * 60 + now.getMinutes());
    }

    function weatherIcon() {
        return BarLogic.weatherIcon(weatherCondition, weatherIsNight());
    }

    // wttr.in reports whatever unit the request resolved to, so read the unit
    // off the string rather than assuming Celsius.
    function weatherCelsius() {
        return BarLogic.weatherCelsius(weatherTemp);
    }

    function weatherColor() {
        return BarLogic.weatherColor(weatherCelsius());
    }

    function weatherTooltip() {
        let body = weatherCondition;
        if (weatherSunrise !== "" && weatherSunset !== "")
            body += "\nSunrise " + weatherSunrise.substring(0, 5)
                + " · Sunset " + weatherSunset.substring(0, 5);
        return body + "\nClick for the full report from wttr.in";
    }

    // CPU and memory share one ramp: neutral until the machine is working,
    // amber under load, red when it is saturated.
    function loadColor(reading) {
        return BarLogic.loadColor(reading);
    }

    function powerProfileText() {
        if (PowerProfiles.profile === PowerProfile.PowerSaver)
            return "󰌪";
        if (PowerProfiles.profile === PowerProfile.Performance)
            return "󰓅";
        return "󰾅";
    }

    function powerProfileName() {
        if (PowerProfiles.profile === PowerProfile.PowerSaver)
            return "Power Saver";
        if (PowerProfiles.profile === PowerProfile.Performance)
            return "Performance";
        return "Balanced";
    }

    function powerProfileColor() {
        if (PowerProfiles.profile === PowerProfile.PowerSaver)
            return Theme.good;
        if (PowerProfiles.profile === PowerProfile.Performance)
            return Theme.warn;
        return Theme.accent;
    }

    function togglePowerProfile() {
        if (PowerProfiles.profile === PowerProfile.PowerSaver)
            PowerProfiles.profile = PowerProfile.Balanced;
        else if (PowerProfiles.profile === PowerProfile.Balanced)
            // Skip a performance step the daemon does not offer, otherwise the
            // write is dropped and the click looks like it did nothing.
            PowerProfiles.profile = PowerProfiles.hasPerformanceProfile
                ? PowerProfile.Performance
                : PowerProfile.PowerSaver;
        else
            PowerProfiles.profile = PowerProfile.PowerSaver;
    }

    function batteryIcon() {
        const device = UPower.displayDevice;
        if (device.state === UPowerDeviceState.Charging
                || device.state === UPowerDeviceState.PendingCharge)
            return "󰂄";
        if (batteryPlugged())
            return "󰚥";
        const percentage = batteryPercentage();
        if (percentage <= 10)
            return "󰂎";
        if (percentage <= 30)
            return "󰁺";
        if (percentage <= 50)
            return "󰁾";
        if (percentage <= 70)
            return "󰂀";
        return "󰁹";
    }

    function batteryPlugged() {
        const state = UPower.displayDevice.state;
        return state === UPowerDeviceState.Charging
            || state === UPowerDeviceState.FullyCharged
            || state === UPowerDeviceState.PendingCharge
            || state === UPowerDeviceState.PendingDischarge;
    }

    function batteryColor() {
        if (batteryPlugged())
            return Theme.good;
        return batteryPercentage() <= 10 ? Theme.bad : Theme.text;
    }

    function batteryPercentage() {
        return Math.round(UPower.displayDevice.percentage * 100);
    }

    function batteryDetails() {
        const device = UPower.displayDevice;
        let details = "Charge: " + batteryPercentage() + "%";
        if (device.timeToEmpty > 0) {
            const hours = Math.floor(device.timeToEmpty / 3600);
            const minutes = Math.round((device.timeToEmpty % 3600) / 60);
            details += "\nEstimated remaining: " + hours + "h " + minutes + "m";
        } else if (device.timeToFull > 0) {
            const hours = Math.floor(device.timeToFull / 3600);
            const minutes = Math.round((device.timeToFull % 3600) / 60);
            details += "\nEstimated until full: " + hours + "h " + minutes + "m";
        }
        if (device.healthSupported)
            details += "\nBattery health: " + Math.round(device.healthPercentage) + "%";
        details += "\nState: " + UPowerDeviceState.toString(device.state);
        return details;
    }

    function audioIcon() {
        if (!sink || !sink.audio || sink.audio.muted)
            return "󰝟";
        const volume = sink.audio.volume;
        if (volume < 0.34)
            return "󰕿";
        if (volume < 0.67)
            return "󰖀";
        return "󰕾";
    }

    // Each workspace keeps its own pastel, so the active pill says which one
    // you are on at a glance (used by the bar and Workspace Overview).
    function workspaceColor(id) {
        const colors = [
            "#8cc8f2", // 1 sky blue
            "#8fd6b8", // 2 mint green
            "#f2a6b8", // 3 rose pink
            "#f0c48a", // 4 peach
            "#c7b2f5", // 5 lavender
            "#80ded9", // 6 aqua
            "#f2a08c", // 7 coral
            "#eee093", // 8 lemon
            "#b2e08a", // 9 sage green
            "#96d8f5"  // 10 ice blue
        ];
        return colors[(id - 1) % colors.length];
    }

    // Shared ALSA port map for AudioMenu across every screen (one query instead
    // of spawning audio-ports.mjs per monitor).
    property var audioPorts: ({})

    function refreshAudioPorts() {
        start(audioPortsProcess);
    }

    Process {
        id: audioPortsProcess
        command: [Quickshell.env("HOME") + "/.config/audio-ports.mjs"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const ports = JSON.parse(text);
                    root.audioPorts = ports && typeof ports === "object" && !Array.isArray(ports) ? ports : {};
                } catch (error) {
                    root.audioPorts = {};
                }
            }
        }
    }

    function workspaceForId(id, screen) {
        const monitor = Hyprland.monitorFor(screen);
        const workspaces = Hyprland.workspaces.values;
        for (let index = 0; index < workspaces.length; index++) {
            const workspace = workspaces[index];
            if (workspace.id === id
                    && workspace.monitor
                    && monitor
                    && workspace.monitor.name === monitor.name)
                return workspace;
        }
        return null;
    }

    function activateWorkspace(id) {
        // Quickshell's workspace.activate() sends Hyprland's legacy
        // `dispatch workspace N`, which a Lua config feeds straight to the Lua
        // parser and rejects with "')' expected near '1'" — the click reaches
        // QML fine, the payload is what Hyprland refuses. Send the same
        // dispatcher hyprland.lua's own mod+1..0 binds use instead.
        Hyprland.dispatch("hl.dsp.focus({ workspace = " + id + " })");
    }


    settings.watchFiles: true

    IpcHandler {
        target: "bar"

        function toggle(): void {
            root.barVisible = !root.barVisible;
        }

        function togglePanel(): void {
            root.togglePanel();
        }

        function toggleOverview(): void {
            root.overviewOpen = !root.overviewOpen;
        }

        function toggleLauncher(): void {
            root.launcherOpen = !root.launcherOpen;
        }

        // The switcher: `altTab 1` opens the row and focuses the previous
        // window (or, while the row is up, the next one along), `altTab -1`
        // goes the other way.
        function altTab(step: int): void {
            root.altTab(step);
        }

        function refreshBrightness(): void {
            // Only the brightness keys ping this, so only they bring up the
            // indicator -- not hypridle's idle dim, which the 30s reload sees.
            root.brightnessFromKeys = true;
            root.reloadBrightness();
        }

        function refreshNightLight(): void {
            root.start(nightLightStateProcess);
        }
    }

    PwObjectTracker {
        objects: [root.sink, root.source].filter(node => node)
    }

    // Notification server, banners, history, Do Not Disturb (replaces dunst).
    Notifications {
        id: notifications
        // Banners share the top-right corner with the indicator; they step
        // down below it while it is up rather than sitting under it.
        topOffset: root.osdShown ? 74 : 0
    }

    Timer {
        interval: 3000
        running: true
        onTriggered: root.osdReady = true
    }

    Timer {
        id: osdHide
        interval: 1500
        onTriggered: root.osdShown = false
    }

    // PipeWire's own change signals, so it shows for the volume keys and for
    // any app or mixer that moves the default sink -- nothing polls.
    Connections {
        target: root.sink ? root.sink.audio : null
        function onVolumeChanged() {
            root.showOsd("volume", root.sink.audio.volume, root.sink.audio.muted);
        }
        function onMutedChanged() {
            root.showOsd("volume", root.sink.audio.volume, root.sink.audio.muted);
        }
    }

    Connections {
        target: root.source ? root.source.audio : null
        function onMutedChanged() {
            root.showOsd("mic", 1, root.source.audio.muted);
        }
    }

    Process {
        id: brightnessProcess
        onExited: {
            root.reloadBrightness();
            if (root.brightnessPending >= 0)
                root.setBrightness(root.brightnessPending / 100);
        }
    }

    Process {
        id: glassProcess
        onExited: {
            if (root.glassPending >= 0) {
                const next = root.glassPending;
                root.glassPending = -1;
                root.setGlassIntensity(next);
            }
        }
    }

    Process {
        id: brightnessRefreshProcess
        command: [Quickshell.env("HOME") + "/.config/brightness.sh", "refresh"]
        onExited: root.reloadBrightness()
    }

    LazyLoader {
        active: root.overviewOpen

        Overview {
            screen: root.focusedScreen()
            shell: root
        }
    }

    LazyLoader {
        active: root.launcherOpen

        Launcher {
            screen: root.focusedScreen()
            shell: root
        }
    }

    LazyLoader {
        active: root.switcherOpen

        AltTab {
            screen: root.focusedScreen()
            shell: root
        }
    }

    LazyLoader {
        active: root.panelOpen

        QuickSettings {
            screen: root.focusedScreen()
            shell: root
            center: notifications
        }
    }

    LazyLoader {
        active: root.osdShown

        Osd {
            screen: root.focusedScreen()
            rightMargin: root.osdRightMargin
            kind: root.osdKind
            value: root.osdValue
            muted: root.osdMuted
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // CPU load is averaged over the whole 3s tick (the delta between two
    // readings), not top's instantaneous sample, so a one-off spike no longer
    // flashes the item amber.
    FileView {
        id: statFile
        path: "/proc/stat"
        onLoaded: root.updateCpu(text())
    }

    // Exists only where performance and efficiency cores are mixed.
    FileView {
        path: "/sys/devices/cpu_core/cpus"
        printErrors: false
        onLoaded: root.performanceCpus = BarLogic.cpuList(text())
    }

    FileView {
        id: memInfoFile
        path: "/proc/meminfo"
        onLoaded: root.updateMemory(text())
    }

    // Docker is gated on the daemon actually running, because docker.service
    // is socket-activated: an unguarded `docker ps` touches /run/docker.sock,
    // which wakes dockerd + containerd (~128 MB) every 15 s and defeats the
    // point of socket activation entirely. dockerd writes /run/docker.pid on
    // start and removes it on exit, so the file existing *is* "the daemon is
    // up" -- read without a process, where this used to be `sh` +
    // `systemctl is-active` every tick. Only with the daemon up does
    // `docker ps` run. "–" means asleep, distinct from the "--" the other
    // items use for "unknown".
    FileView {
        id: dockerPidFile
        path: "/run/docker.pid"
        // Absent is the normal state (daemon asleep), not an error worth a
        // log line every 15 s.
        printErrors: false
        onLoaded: root.start(dockerProcess)
        onLoadFailed: root.dockerText = "–"
    }

    Process {
        id: dockerProcess
        property string lastOut: ""
        // Run docker directly (no sh/grep forks); non-zero exit reads as asleep.
        command: ["docker", "ps", "-q"]
        stdout: StdioCollector {
            onStreamFinished: dockerProcess.lastOut = text
        }
        onStarted: lastOut = ""
        onExited: function (exitCode) {
            if (exitCode !== 0) {
                root.dockerText = "–";
                return;
            }
            const lines = lastOut.trim() === "" ? [] : lastOut.trim().split("\n");
            root.dockerText = String(lines.length);
        }
    }

    Process {
        id: weatherProcess
        // %C is the condition name rather than %c's colour emoji, so the bar can
        // draw a Nerd Font glyph that matches every other icon; %S/%s decide
        // whether the clear-sky glyph is a sun or a moon.
        command: ["curl", "-sf", "--max-time", "10", "https://wttr.in/?format=%C|%t|%S|%s"]
        stdout: StdioCollector {
            onStreamFinished: {
                const fields = text.trim().split("|");
                if (fields.length < 2 || fields[0] === "")
                    return;
                root.weatherCondition = fields[0].trim();
                root.weatherTemp = fields[1].trim();
                root.weatherSunrise = fields.length > 2 ? fields[2].trim() : "";
                root.weatherSunset = fields.length > 3 ? fields[3].trim() : "";
            }
        }
    }

    // Backlight straight from sysfs, the same values brightnessctl reads.
    // The device is found once at startup (intel_backlight here, but it
    // differs by GPU vendor); after that every read is a file read. The
    // brightness keys ping refreshBrightness, so the 30s reload only catches
    // changes made some other way.
    property string backlightDevice: ""

    Process {
        id: backlightDeviceProcess
        command: ["sh", "-c", "ls /sys/class/backlight 2>/dev/null | head -n 1"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.backlightDevice = text.trim()
        }
    }

    FileView {
        id: backlightMaxFile
        path: root.backlightDevice !== ""
            ? "/sys/class/backlight/" + root.backlightDevice + "/max_brightness" : ""
        onLoaded: root.updateBacklight()
    }

    FileView {
        id: backlightFile
        path: root.backlightDevice !== ""
            ? "/sys/class/backlight/" + root.backlightDevice + "/brightness" : ""
        onLoaded: root.updateBacklight()
    }

    // An external monitor's level, as brightness.sh last read or wrote it.
    FileView {
        id: brightnessLevelFile
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/initd-brightness/level"
        // Absent until an external monitor has been adjusted or asked once.
        printErrors: false
        onLoaded: root.updateBacklight()
    }

    function updateBacklight() {
        const percent = focusedIsPanel
            ? BarLogic.backlightPercent(backlightFile.text(), backlightMaxFile.text())
            : BarLogic.externalBrightness(brightnessLevelFile.text(), focusedOutput);
        if (isNaN(percent))
            return;
        const changed = backlightText !== percent + "%";
        backlightText = percent + "%";
        backlightValue = percent / 100;
        if (changed && brightnessFromKeys)
            showOsd("brightness", percent / 100, false);
        brightnessFromKeys = false;
    }

    // Night light state is the hyprsunset process itself, run as the
    // night-light.service user unit (see linux/scripts/night-light-toggle.mjs):
    // on Wayland the CTM resets when hyprsunset exits, so "warm" means
    // "hyprsunset is running". The toggle script pings `qs ipc call bar
    // refreshNightLight` after every switch — keybind, tile click or the
    // 07:00/19:00 schedule timer — so the item never lags; the 5-minute timer
    // below only covers hyprsunset dying on its own.
    Process {
        id: nightLightStateProcess
        command: ["pgrep", "-x", "hyprsunset"]
        onExited: function (exitCode) {
            root.nightLightOn = exitCode === 0;
        }
    }

    // Free space on / (the same btrfs volume as /home here). The one readout
    // that has to be a process: free space lives behind statfs(), which no
    // /proc or /sys file exposes. It changes slowly, so once every 5 minutes.
    Process {
        id: diskProcess
        command: ["df", "-P", "-B1", "/"]
        stdout: StdioCollector {
            onStreamFinished: {
                const usage = BarLogic.diskUsage(text);
                if (!usage)
                    return;
                root.diskText = BarLogic.formatGiB(usage.availableGiB);
                root.diskPercent = usage.percent + "%";
                root.diskTooltip = "Free: " + BarLogic.formatGiB(usage.availableGiB)
                    + " of " + BarLogic.formatGiB(usage.totalGiB)
                    + "\nUsed: " + usage.percent + "%";
            }
        }
    }

    Timer {
        interval: 300000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.start(diskProcess)
    }

    Process {
        id: nightLightToggleProcess
        command: [Quickshell.env("HOME") + "/.config/night-light-toggle.mjs"]
    }

    Timer {
        interval: 3000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            statFile.reload();
            memInfoFile.reload();
        }
    }

    Timer {
        interval: 30000
        repeat: true
        running: true
        // The panel only: an external monitor is never polled over DDC.
        onTriggered: if (root.focusedIsPanel) backlightFile.reload()
    }

    Timer {
        interval: 300000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.start(nightLightStateProcess)
    }

    Timer {
        interval: 15000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: dockerPidFile.reload()
    }

    Timer {
        interval: 1800000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.refreshWeather()
    }

    Variants {
        model: Quickshell.screens

        delegate: Component {
            PanelWindow {
                id: panel

                required property var modelData
                screen: modelData
                visible: root.barVisible
                implicitHeight: 40
                color: "transparent"
                aboveWindows: true
                focusable: false
                exclusionMode: ExclusionMode.Auto

                anchors {
                    top: true
                    left: true
                    right: true
                }

                margins {
                    top: 4
                    // Must equal general.gaps_out in hyprland.lua, so the bar's
                    // edges line up with the tiled windows below it.
                    left: 10
                    right: 10
                }

                WlrLayershell.namespace: "quickshell-bar"
                WlrLayershell.layer: WlrLayer.Top

                // "Keep awake" in quick settings: an idle inhibitor needs a
                // visible surface, and the bar is the one always mapped.
                IdleInhibitor {
                    window: panel
                    enabled: root.keepAwake
                }

                // One continuous full-width macOS 27 Liquid Glass bar aligned with gaps_out.
                // Borderless with a whisper-subtle top catch-light so the dark
                // glass melts cleanly into the wallpaper with no grey frame.
                GlassSurface {
                    id: barSurface

                    anchors.fill: parent
                    surfaceKind: "bar"
                    radius: 14
                    sheenScale: 0.55

                    // Centered Now Playing pill (auto-hides when nothing plays
                    // or when the bar is too narrow for it to sit cleanly).
                    Rectangle {
                        id: mediaPill

                        visible: root.playingMedia !== null
                            && (workspaceRow.implicitWidth + rightRow.implicitWidth + implicitWidth + 48 < barSurface.width)
                        anchors.centerIn: parent
                        height: 30
                        implicitWidth: Math.min(280, mediaRow.implicitWidth + 18)
                        radius: 15
                        color: mediaHover.hovered ? Theme.glassCardHover : Theme.glassCard
                        border.width: 1
                        border.color: mediaHover.hovered ? Theme.glassHighlight : Theme.glassBorder
                        scale: mediaTap.pressed ? 0.96 : 1.0

                        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        Behavior on border.color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                        RowLayout {
                            id: mediaRow
                            anchors {
                                fill: parent
                                leftMargin: 6
                                rightMargin: 10
                            }
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 20
                                Layout.preferredHeight: 20
                                radius: 6
                                color: "#18ffffff"
                                clip: true

                                Image {
                                    anchors.fill: parent
                                    source: root.playingMedia ? root.playingMedia.trackArtUrl : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 40
                                    sourceSize.height: 40
                                    visible: status === Image.Ready
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !(root.playingMedia && root.playingMedia.trackArtUrl)
                                    text: "\u{f0386}"
                                    color: Theme.good
                                    font.family: "FiraCode Nerd Font"
                                    font.pixelSize: 13
                                }
                            }

                            Rectangle {
                                Layout.preferredWidth: 6
                                Layout.preferredHeight: 6
                                radius: 3
                                color: Theme.good
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.maximumWidth: 220
                                text: root.playingMedia
                                    ? (root.playingMedia.trackTitle
                                        + (root.playingMedia.trackArtist ? "  ·  " + root.playingMedia.trackArtist : ""))
                                    : ""
                                color: Theme.text
                                elide: Text.ElideRight
                                font.family: "Inter"
                                font.pixelSize: 14
                                font.weight: Font.Medium
                            }
                        }

                        HoverHandler { id: mediaHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler {
                            id: mediaTap
                            acceptedButtons: Qt.LeftButton
                            onTapped: if (root.playingMedia) root.playingMedia.togglePlaying()
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: if (root.playingMedia) root.playingMedia.next()
                        }
                    }

                    RowLayout {
                        id: barRow
                        anchors {
                            fill: parent
                            leftMargin: 5
                            rightMargin: 8
                            topMargin: 2
                            bottomMargin: 2
                        }
                        spacing: 4

                        // Workspaces: morphing Liquid Glass pastel pills on the left.
                        RowLayout {
                            id: workspaceRow
                            spacing: 4

                            Repeater {
                                model: 10

                                delegate: Rectangle {
                                    id: workspaceButton

                                    required property int index
                                    property int workspaceId: index + 1
                                    property var workspace: root.workspaceForId(workspaceId, panel.screen)
                                    property bool active: workspace && workspace.active

                                    visible: workspace !== null
                                    Layout.preferredWidth: active ? 44 : 30
                                    Layout.preferredHeight: 30
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 15
                                    color: active
                                        ? root.workspaceColor(workspaceId)
                                        : workspaceHover.hovered ? Theme.glassCardHover : "transparent"
                                    border.width: active ? 1 : (workspaceHover.hovered ? 1 : 0)
                                    border.color: active ? "#66ffffff" : Theme.glassBorder
                                    scale: workspaceTap.pressed ? 0.93 : 1.0
                                    clip: true

                                    Behavior on Layout.preferredWidth {
                                        NumberAnimation { duration: 190; easing.type: Easing.OutBack; easing.overshoot: 0.55 }
                                    }

                                    Behavior on color {
                                        ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                                    }

                                    Behavior on scale {
                                        NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                                    }

                                    // Luminous glass top-sheen on active workspace pill.
                                    Rectangle {
                                        visible: workspaceButton.active
                                        anchors.fill: parent
                                        radius: parent.radius
                                        gradient: Gradient {
                                            GradientStop { position: 0.0; color: "#48ffffff" }
                                            GradientStop { position: 0.45; color: "transparent" }
                                            GradientStop { position: 1.0; color: "#14000000" }
                                        }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: workspaceButton.workspaceId
                                        color: workspaceButton.active ? Theme.onAccent : Theme.textMuted
                                        font.family: "Inter"
                                        font.pixelSize: 17
                                        font.weight: workspaceButton.active ? Font.Bold : Font.DemiBold
                                        font.features: { "tnum": 1 }
                                    }

                                    HoverHandler {
                                        id: workspaceHover
                                        cursorShape: Qt.PointingHandCursor
                                    }

                                    TapHandler {
                                        id: workspaceTap
                                        acceptedButtons: Qt.LeftButton
                                        onTapped: root.activateWorkspace(workspaceButton.workspaceId)
                                    }

                                    TapHandler {
                                        acceptedButtons: Qt.RightButton
                                        onTapped: root.overviewOpen = !root.overviewOpen
                                    }
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                        }

                        RowLayout {
                            id: rightRow
                            spacing: 4

                        // Outside: weather (macOS-style uni-color white menubar).
                        BarGroup {
                            BarItem {
                                id: weatherItem

                                icon: root.weatherIcon()
                                iconSize: 26
                                iconSpacing: 7
                                text: root.weatherTemp
                                foreground: Theme.text
                                barWindow: panel
                                tooltipTitle: "Weather"
                                tooltipBody: root.weatherTooltip()
                                clickable: true
                                onClicked: weatherMenu.open()

                                WeatherMenu {
                                    id: weatherMenu
                                    anchorItem: weatherItem
                                    barWindow: panel
                                    shell: root
                                }
                            }
                        }

                        // Dev.
                        BarGroup {
                            BarItem {
                                id: dockerItem

                                icon: "󰡨"
                                iconSize: 27
                                text: root.dockerText
                                foreground: Theme.text
                                barWindow: panel
                                tooltipTitle: "Docker"
                                tooltipBody: (root.dockerText === "–"
                                    ? "Daemon asleep (socket-activated)"
                                    : root.dockerText + " running container"
                                        + (root.dockerText === "1" ? "" : "s"))
                                    + "\nClick to manage containers"
                                clickable: true
                                onClicked: dockerMenu.open()

                                DockerMenu {
                                    id: dockerMenu
                                    anchorItem: dockerItem
                                    barWindow: panel
                                    shell: root
                                }
                            }
                        }

                        // System resources: click any readout for the System Monitor dropdown.
                        BarGroup {
                            id: resourceGroup

                            BarItem {
                                id: cpuItem
                                icon: "󰍛"
                                iconSize: 22
                                text: root.cpuText
                                foreground: root.loadColor(root.cpuText)
                                barWindow: panel
                                tooltipTitle: "Processor"
                                tooltipBody: root.cpuTooltip + "\nClick for cores and top processes"
                                clickable: true
                                onClicked: sysMonMenu.open()
                            }

                            BarItem {
                                icon: "󰘚"
                                iconSize: 24
                                text: root.memoryText
                                foreground: root.loadColor(root.memoryPercent)
                                barWindow: panel
                                tooltipTitle: "Memory"
                                tooltipBody: root.memoryTooltip + "\nClick for top processes"
                                clickable: true
                                onClicked: sysMonMenu.open()
                            }

                            BarItem {
                                icon: "\u{f02ca}"
                                iconSize: 20
                                iconSpacing: 4
                                text: root.diskText
                                foreground: root.loadColor(root.diskPercent)
                                barWindow: panel
                                tooltipTitle: "Disk"
                                tooltipBody: root.diskTooltip + "\nClick for system monitor"
                                clickable: true
                                onClicked: sysMonMenu.open()
                            }

                            SystemMonitorMenu {
                                id: sysMonMenu
                                anchorItem: cpuItem
                                barWindow: panel
                                shell: root
                            }
                        }

                        // Tray apps (1Password, ...).
                        BarGroup {
                            visible: trayRepeater.count > 0

                            Repeater {
                                id: trayRepeater
                                model: ScriptModel {
                                    values: SystemTray.items.values.filter(function (item) {
                                        return BarLogic.trayRole(item.id, item.title) === "other";
                                    })
                                }

                                delegate: TrayIcon {
                                    barWindow: panel
                                }
                            }
                        }

                        // Sound.
                        BarGroup {
                            BarItem {
                                id: audioItem

                                icon: root.audioIcon()
                                iconSize: 23
                                text: root.sink && root.sink.audio
                                    ? Math.round(root.sink.audio.volume * 100) + "%"
                                    : "--%"
                                barWindow: panel
                                foreground: root.sink && root.sink.audio && root.sink.audio.muted
                                    ? Theme.textDisabled
                                    : Theme.text
                                tooltipTitle: "Audio"
                                tooltipBody: (root.sink
                                        ? "Output: " + audioMenu.deviceLabel(root.sink)
                                        : "No audio output")
                                    + (root.sink && root.sink.audio
                                        ? "\nVolume: " + Math.round(root.sink.audio.volume * 100) + "%"
                                            + (root.sink.audio.muted ? "\nMuted" : "")
                                        : "")
                                    + "\nClick to pick a device"
                                    + (root.sink && root.sink.audio
                                        ? "\nRight-click to " + (root.sink.audio.muted ? "unmute" : "mute")
                                        : "")
                                clickable: true
                                onClicked: audioMenu.open()
                                secondaryClickable: !!(root.sink && root.sink.audio)
                                onSecondaryClicked: {
                                    if (root.sink && root.sink.audio)
                                        root.sink.audio.muted = !root.sink.audio.muted;
                                }

                                AudioMenu {
                                    id: audioMenu
                                    anchorItem: audioItem
                                    barWindow: panel
                                    sink: root.sink
                                    ports: root.audioPorts
                                    onRefreshPorts: root.refreshAudioPorts()
                                }
                            }
                        }

                        // Wi-Fi: arcs by signal; dimmed while not connected, struck
                        // through while off.
                        BarGroup {
                            visible: root.wifiDevice !== null

                            BarItem {
                                id: wifiItem

                                drawnIcon: WifiIcon {
                                    color: wifiItem.foreground
                                    strength: root.wifiNetwork ? root.wifiNetwork.signalStrength : 1
                                    off: !Networking.wifiEnabled
                                }
                                barWindow: panel
                                foreground: root.wifiNetwork ? Theme.text : Theme.textDisabled
                                tooltipTitle: "Wi-Fi"
                                tooltipBody: root.wifiTooltip()
                                clickable: true
                                onClicked: wifiMenu.open()

                                WifiMenu {
                                    id: wifiMenu
                                    anchorItem: wifiItem
                                    barWindow: panel
                                    device: root.wifiDevice
                                }
                            }
                        }

                        // Battery.
                        BarGroup {
                            BarItem {
                                visible: UPower.displayDevice.ready && UPower.displayDevice.isLaptopBattery
                                icon: root.batteryIcon()
                                iconSize: 20
                                iconSpacing: 2
                                text: root.batteryPercentage() + "%"
                                barWindow: panel
                                foreground: root.batteryColor()
                                tooltipTitle: "Battery"
                                tooltipBody: root.batteryDetails()
                            }
                        }

                        // Quick settings.
                        BarItem {
                            id: quickSettingsButton
                            Component.onCompleted: root.quickSettingsButtons[panel.screen.name] = quickSettingsButton
                            icon: notifications.doNotDisturb ? "\u{f009b}" : "\u{f1542}"
                            iconSize: 21
                            text: notifications.history.length > 0 ? String(notifications.history.length) : ""
                            barWindow: panel
                            background: root.panelOpen ? "#22ffffff" : "transparent"
                            foreground: notifications.doNotDisturb ? Theme.textDim : Theme.text
                            clickable: true
                            tooltipTitle: "Quick settings"
                            tooltipBody: notifications.history.length > 0
                                ? notifications.history.length + " notification" + (notifications.history.length === 1 ? "" : "s")
                                : "No notifications"
                            onClicked: root.togglePanel()
                        }

                        BarItem {
                            id: dateItem
                            text: Qt.formatDateTime(clock.date, "ddd, dd MMM  ·  HH:mm")
                            barWindow: panel
                            foreground: Theme.text
                            clickable: true
                            onClicked: calendar.open()

                            CalendarPopup {
                                id: calendar
                                anchorItem: dateItem
                                barWindow: panel
                            }
                        }
                        }
                    }
                }
            }
        }
    }
}
