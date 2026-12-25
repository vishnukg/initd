import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Wayland
import "bar-logic.mjs" as BarLogic

// Quick settings Control Center: translucent glass cards, circular icon badges,
// unified volume/brightness card, media player, power drawer and notification
// history — matching the frosted card language of DockerMenu, AudioMenu,
// WeatherMenu and CalendarPopup. Opened by the bar's button or $mod+a
// (`qs ipc call bar togglePanel`); Esc or a click outside closes it.
PanelWindow {
    id: sheet

    required property var shell
    // The Notifications scope. Not called `notifications`: inside the
    // LazyLoader that creates this, `notifications: notifications` would bind
    // the property to itself (undefined) before reaching shell.qml's id.
    required property var center

    readonly property var sink: shell.sink
    readonly property var player: {
        const players = Mpris.players.values;
        let fallback = null;
        for (let i = 0; i < players.length; i++) {
            if (players[i].isPlaying)
                return players[i];
            if (!fallback && players[i].trackTitle)
                fallback = players[i];
        }
        return fallback;
    }
    readonly property var adapter: Bluetooth.defaultAdapter

    // "main", or a detail page opened by a tile's arrow: "wifi" | "bluetooth" | "displays".
    property string page: "main"
    readonly property var wifiDevice: Networking.devices.values.find(d => d.type === DeviceType.Wifi) || null
    readonly property var wifiNetworks: wifiDevice ? BarLogic.wifiNetworkList(wifiDevice.networks.values) : []
    readonly property var btDevices: Bluetooth.devices.values
        .filter(d => d.paired || d.bonded)
        .sort(BarLogic.compareBluetoothDevices)

    // Scan for networks only while the Wi-Fi page is open, never in the
    // background, and stop when the sheet goes away.
    onPageChanged: if (wifiDevice) wifiDevice.scannerEnabled = page === "wifi"
    Component.onDestruction: if (wifiDevice) wifiDevice.scannerEnabled = false

    function back() {
        if (page !== "main")
            page = "main";
        else
            close();
    }

    function btTag(device) {
        if (device.state === BluetoothDeviceState.Connecting)
            return "Connecting…";
        if (device.state === BluetoothDeviceState.Disconnecting)
            return "Disconnecting…";
        if (device.connected && device.batteryAvailable) {
            const percent = BarLogic.batteryPercent(device.battery);
            if (!isNaN(percent))
                return "Connected  ·  " + percent + "%";
        }
        return device.connected ? "Connected" : "";
    }

    function btToggle(device) {
        if (device.state === BluetoothDeviceState.Connecting
                || device.state === BluetoothDeviceState.Disconnecting)
            return;
        if (device.connected)
            device.disconnect();
        else
            device.connect();
    }

    function wifiTag(network) {
        if (network.connected)
            return "Connected";
        if (network.stateChanging)
            return "Connecting…";
        return network.known ? "Saved" : "";
    }

    // Power actions need a second click within 3 s, so a stray click never
    // shuts the machine down.
    property string armed: ""

    function close() {
        shell.panelOpen = false;
    }

    function run(command) {
        Quickshell.execDetached(command);
        close();
    }

    function power(action, command) {
        if (armed === action) {
            run(command);
            return;
        }
        armed = action;
        disarm.restart();
    }

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: 432
    implicitHeight: body.implicitHeight + 28

    anchors {
        top: true
        right: true
    }

    margins {
        top: 52
        right: 10
    }

    WlrLayershell.namespace: "quickshell-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    // Exclusive so Esc reaches it; Hyprland's own binds still work, and the
    // focus grab below closes the sheet on any click outside it.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    // Monitor profiles (hyprmoncfg). Lives as long as the sheet: one status
    // call per opening.
    Displays {
        id: displays
    }

    HyprlandFocusGrab {
        windows: [sheet]
        active: true
        onCleared: sheet.close()
    }

    FileView {
        id: rotateFile
        property bool on: false
        path: Quickshell.env("HOME") + "/.local/state/initd/wallpaper-rotate"
        onLoaded: on = true
        onLoadFailed: on = false
    }

    Timer {
        id: disarm
        interval: 3000
        onTriggered: sheet.armed = ""
    }

    GlassSurface {
        id: panelSurface
        anchors.fill: parent
        radius: 22
        transformOrigin: Item.TopRight

        Component.onCompleted: panelEnterAnim.restart()

        ParallelAnimation {
            id: panelEnterAnim
            NumberAnimation { target: panelSurface; property: "opacity"; from: 0; to: 1; duration: 130; easing.type: Easing.OutCubic }
            NumberAnimation { target: panelSurface; property: "scale"; from: 0.97; to: 1.0; duration: 155; easing.type: Easing.OutCubic }
        }

        focus: true
        Keys.onEscapePressed: sheet.back()

        ColumnLayout {
            id: body
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
            spacing: 0

            // =================================================================
            // MAIN PAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "main"
                spacing: 12

                // --- Header: status pill + Lock & Power buttons ---
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        implicitWidth: statusPillRow.implicitWidth + 18
                        implicitHeight: 32
                        radius: 16
                        color: Theme.glassCard
                        border.width: 1
                        border.color: Theme.glassInnerRim

                        Row {
                            id: statusPillRow
                            anchors.centerIn: parent
                            spacing: 7

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: UPower.displayDevice.isLaptopBattery
                                    ? sheet.shell.batteryIcon() : "\u{f00ed}"
                                color: UPower.displayDevice.isLaptopBattery
                                    ? sheet.shell.batteryColor() : Theme.text
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 16
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: UPower.displayDevice.isLaptopBattery
                                    ? sheet.shell.batteryPercentage() + "%"
                                        + (sheet.shell.batteryPlugged() ? "  ·  Charging" : "")
                                    : Qt.formatDateTime(sheet.shell.clockDate, "ddd, d MMM")
                                color: Theme.text
                                font.family: "Inter"
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                                font.features: { "tnum": 1 }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    HeaderButton {
                        glyph: "\u{f033e}"
                        onClicked: sheet.run(["loginctl", "lock-session"])
                    }

                    HeaderButton {
                        glyph: "\u{f0425}"
                        destructive: true
                        active: powerRow.visible
                        onClicked: {
                            powerRow.visible = !powerRow.visible;
                            if (!powerRow.visible)
                                sheet.armed = "";
                        }
                    }
                }

                // --- Power actions drawer (two-step confirmation) ---
                RowLayout {
                    id: powerRow
                    Layout.fillWidth: true
                    visible: false
                    spacing: 6

                    Repeater {
                        model: [
                            { id: "suspend", label: "Sleep", glyph: "\u{f04b2}", command: ["systemctl", "suspend"] },
                            { id: "logout", label: "Log out", glyph: "\u{f0343}", command: ["hyprctl", "dispatch", "hl.dsp.exit()"] },
                            { id: "reboot", label: "Restart", glyph: "\u{f0709}", command: ["systemctl", "reboot"] },
                            { id: "poweroff", label: "Shut down", glyph: "\u{f0425}", command: ["systemctl", "poweroff"] },
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isArmed: sheet.armed === modelData.id
                            Layout.fillWidth: true
                            implicitHeight: 54
                            radius: 13
                            color: isArmed
                                ? Theme.bad
                                : powerHover.hovered ? "#22e0788a" : "#0effffff"
                            border.width: 1
                            border.color: isArmed
                                ? Theme.bad
                                : powerHover.hovered ? "#40e0788a" : "#14ffffff"

                            Behavior on color {
                                ColorAnimation { duration: 110 }
                            }

                            Column {
                                anchors.centerIn: parent
                                spacing: 3

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData.glyph
                                    color: isArmed ? Theme.onAccent : (powerHover.hovered ? Theme.bad : Theme.text)
                                    font.family: "FiraCode Nerd Font"
                                    font.pixelSize: 17
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: isArmed ? "Confirm" : modelData.label
                                    color: isArmed ? Theme.onAccent : Theme.textMuted
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                            }

                            HoverHandler {
                                id: powerHover
                                cursorShape: Qt.PointingHandCursor
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sheet.power(modelData.id, modelData.command)
                            }
                        }
                    }
                }

                // --- Quick toggles grid (tinted glass cards + circular icon badges) ---
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: 8
                    columnSpacing: 8

                    Tile {
                        glyph: Networking.wifiEnabled ? "\u{f05a9}" : "\u{f05aa}"
                        title: "Wi-Fi"
                        detail: !Networking.wifiEnabled ? "Off" : sheet.shell.wifiConnected ? "Connected" : "Not connected"
                        on: Networking.wifiEnabled
                        accentColor: Theme.accent
                        expandable: true
                        onClicked: Networking.wifiEnabled = !Networking.wifiEnabled
                        onExpanded: sheet.page = "wifi"
                    }

                    Tile {
                        glyph: sheet.adapter && sheet.adapter.enabled ? "\u{f00af}" : "\u{f00b2}"
                        title: "Bluetooth"
                        detail: !sheet.adapter ? "Unavailable" : sheet.adapter.enabled ? "On" : "Off"
                        on: !!sheet.adapter && sheet.adapter.enabled
                        accentColor: Theme.accent
                        expandable: true
                        onClicked: if (sheet.adapter) sheet.adapter.enabled = !sheet.adapter.enabled
                        onExpanded: sheet.page = "bluetooth"
                    }

                    Tile {
                        glyph: "\u{f0335}"
                        title: "Night light"
                        detail: sheet.shell.nightLightOn ? "Warm · 4500K" : "Off"
                        on: sheet.shell.nightLightOn
                        accentColor: Theme.accent
                        onClicked: sheet.shell.toggleNightLight()
                    }

                    Tile {
                        glyph: sheet.center.doNotDisturb ? "\u{f009b}" : "\u{f009a}"
                        title: "Do Not Disturb"
                        detail: sheet.center.doNotDisturb ? "Silenced" : "Off"
                        on: sheet.center.doNotDisturb
                        accentColor: Theme.accent
                        onClicked: sheet.center.doNotDisturb = !sheet.center.doNotDisturb
                    }

                    Tile {
                        glyph: sheet.shell.powerProfileText()
                        title: "Power mode"
                        detail: sheet.shell.powerProfileName()
                        on: true
                        accentColor: sheet.shell.powerProfileColor()
                        onClicked: sheet.shell.togglePowerProfile()
                    }

                    Tile {
                        glyph: "\u{f0176}"
                        title: "Keep awake"
                        detail: sheet.shell.keepAwake ? "No auto-lock" : "Off"
                        on: sheet.shell.keepAwake
                        accentColor: Theme.good
                        onClicked: sheet.shell.keepAwake = !sheet.shell.keepAwake
                    }
                }

                // --- Compact utility strip: Displays + Wallpaper (with inline Rotate toggle) ---
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    // Displays row
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 50
                        radius: 14
                        color: displayRowHover.hovered ? Theme.glassCardHover : Theme.glassCard
                        border.width: 1
                        border.color: displayRowHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

                        Behavior on color { ColorAnimation { duration: 115; easing.type: Easing.OutCubic } }

                        RowLayout {
                            anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 32
                                Layout.preferredHeight: 32
                                radius: 16
                                color: "#14ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "\u{f0379}"
                                    color: Theme.text
                                    font.family: "FiraCode Nerd Font"
                                    font.pixelSize: 17
                                }
                            }

                            Text {
                                text: "Displays"
                                color: Theme.text
                                font.family: "Inter"
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: dispBadge.implicitWidth + 14
                                implicitHeight: 24
                                radius: 12
                                color: "#14ffffff"

                                Text {
                                    id: dispBadge
                                    anchors.centerIn: parent
                                    text: displays.activeProfile !== "" ? displays.activeProfile
                                        : displays.enabledCount + (displays.enabledCount === 1 ? " display" : " displays")
                                    color: Theme.textMuted
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                            }

                            Text {
                                text: "\u{f0142}"
                                color: Theme.textDim
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 17
                            }
                        }

                        HoverHandler { id: displayRowHover; cursorShape: Qt.PointingHandCursor }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.page = "displays"
                        }
                    }

                    // Wallpaper row + inline hourly rotation pill
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 52
                        radius: 14
                        color: wallRowHover.hovered ? Theme.glassCardHover : Theme.glassCard
                        border.width: 1
                        border.color: wallRowHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

                        Behavior on color { ColorAnimation { duration: 115; easing.type: Easing.OutCubic } }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.run(["node", Quickshell.env("HOME") + "/.config/wallpaper.mjs", "pick"])
                        }

                        HoverHandler { id: wallRowHover; cursorShape: Qt.PointingHandCursor }

                        RowLayout {
                            anchors { fill: parent; leftMargin: 11; rightMargin: 8 }
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 32
                                Layout.preferredHeight: 32
                                radius: 16
                                color: "#14ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "\u{f0e09}"
                                    color: Theme.text
                                    font.family: "FiraCode Nerd Font"
                                    font.pixelSize: 17
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Text {
                                    text: "Wallpaper"
                                    color: Theme.text
                                    font.family: "Inter"
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    text: "Choose background…"
                                    color: Theme.textDim
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                }
                            }

                            // Inline rotation toggle pill
                            Rectangle {
                                implicitWidth: rotPillRow.implicitWidth + 16
                                implicitHeight: 30
                                radius: 15
                                color: rotateFile.on
                                    ? (rotHover.hovered ? "#308cc8f2" : "#228cc8f2")
                                    : (rotHover.hovered ? "#1cffffff" : "#0effffff")
                                border.width: 1
                                border.color: rotateFile.on ? "#508cc8f2" : "#18ffffff"

                                Behavior on color { ColorAnimation { duration: 85 } }

                                Row {
                                    id: rotPillRow
                                    anchors.centerIn: parent
                                    spacing: 5

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "\u{f0456}"
                                        color: rotateFile.on ? Theme.accent : Theme.textMuted
                                        font.family: "FiraCode Nerd Font"
                                        font.pixelSize: 14
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: rotateFile.on ? "Hourly" : "Rotate"
                                        color: rotateFile.on ? Theme.accent : Theme.textMuted
                                        font.family: "Inter"
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }
                                }

                                HoverHandler { id: rotHover; cursorShape: Qt.PointingHandCursor }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        rotateFile.on = !rotateFile.on;
                                        Quickshell.execDetached(["node", Quickshell.env("HOME") + "/.config/wallpaper.mjs",
                                            "rotation", rotateFile.on ? "on" : "off"]);
                                    }
                                }
                            }
                        }
                    }
                }

                // --- Unified Sliders card (Volume + Brightness + macOS 27 Liquid Glass) ---
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: slidersCol.implicitHeight + 22
                    radius: 16
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    ColumnLayout {
                        id: slidersCol
                        anchors { fill: parent; margins: 11 }
                        spacing: 11

                        SliderRow {
                            Layout.fillWidth: true
                            glyph: sheet.shell.audioIcon()
                            value: sheet.sink && sheet.sink.audio ? sheet.sink.audio.volume : 0
                            muted: !sheet.sink || !sheet.sink.audio || sheet.sink.audio.muted
                            accentColor: Theme.accent
                            onGlyphClicked: if (sheet.sink && sheet.sink.audio) sheet.sink.audio.muted = !sheet.sink.audio.muted
                            onMoved: v => {
                                if (sheet.sink && sheet.sink.audio) {
                                    sheet.sink.audio.muted = false;
                                    sheet.sink.audio.volume = v;
                                }
                            }
                        }

                        SliderRow {
                            Layout.fillWidth: true
                            glyph: "\u{f00df}"
                            value: sheet.shell.backlightValue
                            minimum: 0.02
                            accentColor: Theme.accent
                            onMoved: v => sheet.shell.setBrightness(v)
                        }

                        SliderRow {
                            Layout.fillWidth: true
                            glyph: "\u{f05cc}"
                            value: Theme.glassIntensity
                            minimum: 0.0
                            accentColor: Theme.accentAlt
                            valueLabel: Theme.glassLabel
                            onGlyphClicked: sheet.shell.cycleGlassPreset()
                            onMoved: v => sheet.shell.setGlassIntensity(v)
                        }
                    }
                }

                // --- Now playing card ---
                Rectangle {
                    Layout.fillWidth: true
                    visible: sheet.player !== null
                    implicitHeight: 68
                    radius: 16
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    RowLayout {
                        anchors { fill: parent; margins: 9 }
                        spacing: 11

                        Rectangle {
                            Layout.preferredWidth: 50
                            Layout.preferredHeight: 50
                            radius: 11
                            color: "#14ffffff"
                            border.width: 1
                            border.color: "#18ffffff"
                            clip: true

                            Image {
                                anchors.fill: parent
                                source: sheet.player ? sheet.player.trackArtUrl : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: 100
                                sourceSize.height: 100
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: sheet.player ? (sheet.player.trackTitle || "Unknown title") : ""
                                color: Theme.text
                                elide: Text.ElideRight
                                font.family: "Inter"
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                            }

                            Text {
                                Layout.fillWidth: true
                                text: sheet.player ? (sheet.player.trackArtist || sheet.player.identity) : ""
                                color: Theme.textDim
                                elide: Text.ElideRight
                                font.family: "Inter"
                                font.pixelSize: 13
                            }
                        }

                        HeaderButton {
                            glyph: "\u{f04ae}"
                            size: 32
                            onClicked: if (sheet.player) sheet.player.previous()
                        }

                        HeaderButton {
                            glyph: sheet.player && sheet.player.isPlaying ? "\u{f03e4}" : "\u{f040a}"
                            size: 34
                            accentFill: true
                            onClicked: if (sheet.player) sheet.player.togglePlaying()
                        }

                        HeaderButton {
                            glyph: "\u{f04ad}"
                            size: 32
                            onClicked: if (sheet.player) sheet.player.next()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: "#16ffffff"
                }

                // --- Notifications ---
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Notifications"
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        visible: sheet.center.history.length > 0
                        implicitWidth: notifCountText.implicitWidth + 12
                        implicitHeight: 20
                        radius: 10
                        color: "#22ffffff"

                        Text {
                            id: notifCountText
                            anchors.centerIn: parent
                            text: String(sheet.center.history.length)
                            color: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: sheet.center.history.length > 0
                        implicitWidth: clearLabel.implicitWidth + 16
                        implicitHeight: 24
                        radius: 12
                        color: clearHover.hovered ? "#22ffffff" : "#10ffffff"

                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            id: clearLabel
                            anchors.centerIn: parent
                            text: "Clear all"
                            color: clearHover.hovered ? Theme.text : Theme.textMuted
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.center.clearAll()
                        }
                    }
                }

                Row {
                    Layout.alignment: Qt.AlignHCenter
                    visible: sheet.center.history.length === 0
                    topPadding: 4
                    bottomPadding: 6
                    spacing: 7

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u{f009a}"
                        color: Theme.textDisabled
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 14
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "You're all caught up"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 12
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: sheet.center.history.length > 0
                    implicitHeight: Math.min(list.implicitHeight, 300)
                    contentHeight: list.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: list
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: ScriptModel {
                                values: sheet.center.history
                            }

                            delegate: NotificationCard {
                                required property var modelData
                                notification: modelData
                                width: list.width
                                compact: true
                                elevated: false
                                radius: 14
                            }
                        }
                    }
                }
            }

            // =================================================================
            // WI-FI SUBPAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "wifi"
                spacing: 8

                PageHeader {
                    title: "Wi-Fi"
                    on: Networking.wifiEnabled
                    onToggled: Networking.wifiEnabled = !Networking.wifiEnabled
                    onBack: sheet.page = "main"
                }

                Text {
                    Layout.fillWidth: true
                    visible: !Networking.wifiEnabled || sheet.wifiNetworks.length === 0
                    topPadding: 12
                    bottomPadding: 12
                    horizontalAlignment: Text.AlignHCenter
                    text: !Networking.wifiEnabled ? "Wi-Fi is off" : "Looking for networks…"
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 12
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: Networking.wifiEnabled && sheet.wifiNetworks.length > 0
                    implicitHeight: Math.min(networkList.implicitHeight, 360)
                    contentHeight: networkList.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: networkList
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: ScriptModel {
                                values: sheet.wifiNetworks
                            }

                            delegate: ListRow {
                                required property var modelData
                                width: networkList.width
                                glyph: BarLogic.wifiSignalIcon(modelData.signalStrength)
                                label: modelData.name
                                tag: sheet.wifiTag(modelData)
                                trailing: modelData.security === WifiSecurityType.Open ? "" : "\u{f033e}"
                                highlighted: modelData.connected
                                // A secured network not yet saved: NetworkManager
                                // asks nm-applet (still running as its secret
                                // agent) for the password in a dialog.
                                onClicked: modelData.connected ? modelData.disconnect() : modelData.connect()
                            }
                        }
                    }
                }

                ListRow {
                    Layout.fillWidth: true
                    glyph: "\u{f0493}"
                    label: "Network settings…"
                    onClicked: sheet.run(["nm-connection-editor"])
                }
            }

            // =================================================================
            // BLUETOOTH SUBPAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "bluetooth"
                spacing: 8

                PageHeader {
                    title: "Bluetooth"
                    on: !!sheet.adapter && sheet.adapter.enabled
                    onToggled: if (sheet.adapter) sheet.adapter.enabled = !sheet.adapter.enabled
                    onBack: sheet.page = "main"
                }

                Text {
                    Layout.fillWidth: true
                    visible: !sheet.adapter || !sheet.adapter.enabled || sheet.btDevices.length === 0
                    topPadding: 12
                    bottomPadding: 12
                    horizontalAlignment: Text.AlignHCenter
                    text: !sheet.adapter ? "No Bluetooth adapter"
                        : !sheet.adapter.enabled ? "Bluetooth is off" : "No paired devices"
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 12
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: !!sheet.adapter && sheet.adapter.enabled && sheet.btDevices.length > 0
                    implicitHeight: Math.min(deviceList.implicitHeight, 360)
                    contentHeight: deviceList.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: deviceList
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: ScriptModel {
                                values: sheet.btDevices
                            }

                            delegate: ListRow {
                                required property var modelData
                                width: deviceList.width
                                glyph: BarLogic.bluetoothDeviceIcon(modelData.icon)
                                label: modelData.name || modelData.address
                                tag: sheet.btTag(modelData)
                                highlighted: modelData.connected
                                onClicked: sheet.btToggle(modelData)
                            }
                        }
                    }
                }

                ListRow {
                    Layout.fillWidth: true
                    glyph: "\u{f0493}"
                    label: "Bluetooth settings…"
                    onClicked: sheet.run(["blueman-manager"])
                }
            }

            // =================================================================
            // DISPLAYS SUBPAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "displays"
                spacing: 6

                PageHeader {
                    title: "Displays"
                    showSwitch: false
                    onBack: sheet.page = "main"
                }

                SectionLabel { text: "Connected" }

                Repeater {
                    model: displays.monitors.filter(m => m.enabled)

                    delegate: ListRow {
                        required property var modelData
                        Layout.fillWidth: true
                        glyph: displays.monitorIcon(modelData)
                        label: displays.monitorLabel(modelData)
                        tag: displays.monitorTag(modelData)
                        interactive: false
                    }
                }

                SectionLabel {
                    text: "Profiles"
                    visible: displays.profiles.length > 0
                }

                Repeater {
                    model: displays.profiles

                    delegate: ListRow {
                        required property var modelData
                        Layout.fillWidth: true
                        glyph: modelData.active ? "\u{f012c}" : "\u{f0379}"
                        label: modelData.name
                        tag: displays.profileTag(modelData)
                        highlighted: modelData.active
                        onClicked: {
                            displays.applyProfile(modelData.name);
                            sheet.close();
                        }
                    }
                }

                ListRow {
                    Layout.fillWidth: true
                    glyph: "\u{f0493}"
                    label: "Arrange displays…"
                    tag: "hyprmoncfg tui: modes, positions, new profiles"
                    onClicked: sheet.run(["kitty", "-e", "hyprmoncfg", "tui"])
                }
            }
        }
    }

    // =========================================================================
    // COMPONENTS
    // =========================================================================

    component HeaderButton: Rectangle {
        id: hbtn
        property string glyph: ""
        property int size: 32
        property bool active: false
        property bool accentFill: false
        property bool destructive: false
        signal clicked()

        implicitWidth: size
        implicitHeight: size
        radius: size / 2
        color: accentFill
            ? (hbtnHover.hovered ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
            : active
                ? (destructive ? "#2be0788a" : "#268cc8f2")
                : hbtnHover.hovered
                    ? (destructive ? "#20e0788a" : "#1effffff")
                    : "#0effffff"
        border.width: accentFill ? 0 : 1
        border.color: active
            ? (destructive ? "#50e0788a" : "#488cc8f2")
            : (hbtnHover.hovered ? "#24ffffff" : "#14ffffff")

        Behavior on color { ColorAnimation { duration: 85 } }

        Text {
            anchors.centerIn: parent
            text: hbtn.glyph
            color: hbtn.accentFill
                ? Theme.onAccent
                : (hbtn.active && hbtn.destructive)
                    ? Theme.bad
                    : Theme.text
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 16
        }

        HoverHandler { id: hbtnHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: hbtn.clicked()
        }
    }

    // macOS 27 Liquid Glass Control Center tile: luminous circular icon badge,
    // subtle glass bevel, and accent-tinted optical fill when active.
    component Tile: Rectangle {
        id: tile
        property string glyph: ""
        property string title: ""
        property string detail: ""
        property bool on: false
        property bool expandable: false
        property color accentColor: Theme.accent
        signal clicked()
        signal expanded()

        Layout.fillWidth: true
        implicitHeight: 62
        radius: 16
        color: on
            ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, tileHover.hovered ? 0.25 : 0.17)
            : (tileHover.hovered ? Theme.glassCardHover : Theme.glassCard)
        border.width: 1
        border.color: on
            ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, tileHover.hovered ? 0.58 : 0.38)
            : (tileHover.hovered ? Theme.glassBorder : Theme.glassInnerRim)
        scale: tileArea.pressed ? 0.97 : 1.0
        clip: true

        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on border.color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

        // Subtle glass catch-light across the top of each tile.
        Rectangle {
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                topMargin: 1
                leftMargin: 14
                rightMargin: 14
            }
            height: 1
            color: tile.on ? "#28ffffff" : Theme.glassInnerRim
        }

        RowLayout {
            anchors { fill: parent; leftMargin: 11; rightMargin: tile.expandable ? 36 : 11 }
            spacing: 10

            // Circular icon badge
            Rectangle {
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
                radius: 18
                color: tile.on ? tile.accentColor : "#18ffffff"
                border.width: tile.on ? 1 : 0
                border.color: "#55ffffff"

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: tile.glyph
                    color: tile.on ? Theme.onAccent : Theme.textMuted
                    font.family: "FiraCode Nerd Font"
                    font.pixelSize: 18
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: tile.title
                    color: Theme.text
                    elide: Text.ElideRight
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.fillWidth: true
                    text: tile.detail
                    color: tile.on ? Theme.textMuted : Theme.textDim
                    elide: Text.ElideRight
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
            }
        }

        HoverHandler { id: tileHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
            id: tileArea
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.clicked()
        }

        Rectangle {
            visible: tile.expandable
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: 6 }
            width: 26
            height: 36
            radius: 9
            color: arrowArea.containsMouse ? "#20ffffff" : "transparent"

            Behavior on color { ColorAnimation { duration: 100 } }

            Text {
                anchors.centerIn: parent
                text: "\u{f0142}"
                color: tile.on ? Theme.text : Theme.textDim
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 16
            }

            MouseArea {
                id: arrowArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tile.expanded()
            }
        }
    }

    component PageHeader: RowLayout {
        id: header
        property string title: ""
        property bool on: false
        property bool showSwitch: true
        signal toggled()
        signal back()

        Layout.fillWidth: true
        Layout.bottomMargin: 4
        spacing: 10

        HeaderButton {
            glyph: "\u{f0141}"
            onClicked: header.back()
        }

        Text {
            Layout.fillWidth: true
            text: header.title
            color: Theme.text
            font.family: "Inter"
            font.pixelSize: 16
            font.weight: Font.DemiBold
        }

        Rectangle {
            visible: header.showSwitch
            implicitWidth: 44
            implicitHeight: 24
            radius: 12
            color: header.on ? Theme.accent : "#24ffffff"

            Behavior on color { ColorAnimation { duration: 95 } }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                y: 3
                x: header.on ? parent.width - width - 3 : 3
                color: header.on ? Theme.onAccent : Theme.textMuted
                Behavior on x { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: header.toggled()
            }
        }
    }

    component ListRow: Rectangle {
        id: row
        property string glyph: ""
        property string label: ""
        property string tag: ""
        property string trailing: ""
        property bool highlighted: false
        property bool interactive: true
        signal clicked()

        implicitHeight: tag !== "" ? 54 : 46
        radius: 13
        color: row.highlighted
            ? (row.interactive && rowArea.containsMouse ? "#308cc8f2" : "#228cc8f2")
            : (row.interactive && rowArea.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.width: 1
        border.color: row.highlighted
            ? "#588cc8f2"
            : (row.interactive && rowArea.containsMouse ? Theme.glassBorder : Theme.glassInnerRim)

        Behavior on color { ColorAnimation { duration: 110; easing.type: Easing.OutCubic } }

        RowLayout {
            anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
            spacing: 10

            Text {
                Layout.preferredWidth: 22
                horizontalAlignment: Text.AlignHCenter
                text: row.glyph
                color: row.highlighted ? Theme.accent : Theme.textMuted
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 18
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: row.label
                    color: row.highlighted ? Theme.text : Theme.textMuted
                    elide: Text.ElideRight
                    font.family: "Inter"
                    font.pixelSize: 15
                    font.weight: row.highlighted ? Font.DemiBold : Font.Medium
                }

                Text {
                    Layout.fillWidth: true
                    visible: row.tag !== ""
                    text: row.tag
                    color: row.highlighted ? Theme.textMuted : Theme.textDim
                    elide: Text.ElideRight
                    font.family: "Inter"
                    font.pixelSize: 12
                }
            }

            Text {
                visible: row.trailing !== ""
                text: row.trailing
                color: Theme.textDim
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 14
            }
        }

        MouseArea {
            id: rowArea
            anchors.fill: parent
            enabled: row.interactive
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: row.clicked()
        }
    }

    component SectionLabel: Text {
        Layout.fillWidth: true
        Layout.topMargin: 4
        leftPadding: 4
        color: Theme.textDim
        font.family: "Inter"
        font.pixelSize: 11
        font.weight: Font.DemiBold
    }

    component SliderRow: RowLayout {
        id: slider
        property string glyph: ""
        property real value: 0
        property real minimum: 0
        property bool muted: false
        property color accentColor: Theme.accent
        property string valueLabel: ""
        signal moved(real v)
        signal glyphClicked()

        readonly property real clamped: Math.max(0, Math.min(1, value))
        spacing: 10

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: glyphHover.hovered ? Theme.glassCardHover : "transparent"

            Behavior on color { ColorAnimation { duration: 110; easing.type: Easing.OutCubic } }

            Text {
                anchors.centerIn: parent
                text: slider.glyph
                color: slider.muted ? Theme.textDim : Theme.textMuted
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 17
            }

            HoverHandler { id: glyphHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: slider.glyphClicked()
            }
        }

        // macOS 27 Control Center Liquid Glass capsule slider with luminous
        // floating glass thumb.
        Item {
            id: track
            Layout.fillWidth: true
            implicitHeight: 24

            Rectangle {
                id: trackGroove
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 20
                radius: 10
                color: "#1cffffff"
                border.width: 1
                border.color: trackHover.hovered || trackArea.pressed ? Theme.glassBorder : Theme.glassInnerRim
                clip: true

                Behavior on border.color { ColorAnimation { duration: 110 } }

                Rectangle {
                    id: fillBar
                    height: parent.height
                    radius: 10
                    width: Math.max(height, parent.width * slider.clamped)
                    color: slider.muted ? Theme.textDisabled : slider.accentColor
                    Behavior on width { NumberAnimation { duration: 65; easing.type: Easing.OutCubic } }

                    // Glass gloss gradient across the active slider fill.
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "#42ffffff" }
                            GradientStop { position: 0.55; color: "transparent" }
                            GradientStop { position: 1.0; color: "#14000000" }
                        }
                    }
                }

                // Luminous white macOS circular thumb seated inside the fill tip.
                Rectangle {
                    width: 16
                    height: 16
                    radius: 8
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(2, Math.min(parent.width - width - 2, fillBar.width - width - 2))
                    color: "#f6f9ff"
                    border.width: 1
                    border.color: "#44000000"
                    scale: trackArea.pressed ? 1.08 : (trackHover.hovered ? 1.04 : 1.0)
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
                }
            }

            HoverHandler { id: trackHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
                id: trackArea
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                function apply(x) {
                    slider.moved(Math.max(slider.minimum, Math.min(1, x / width)));
                }
                onPressed: mouse => apply(mouse.x)
                onPositionChanged: mouse => { if (pressed) apply(mouse.x); }
            }
        }

        Text {
            Layout.preferredWidth: 56
            horizontalAlignment: Text.AlignRight
            text: slider.valueLabel !== ""
                ? slider.valueLabel
                : (slider.muted ? "Mute" : Math.round(slider.clamped * 100) + "%")
            color: slider.muted ? Theme.textDim : Theme.textMuted
            font.family: "Inter"
            font.pixelSize: 13
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
    }
}
