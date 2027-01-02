import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "bar-logic.mjs" as BarLogic

// Control Center: clear sectioned Liquid Glass layout with equal-prominence
// Bluetooth & Displays cards, full-label 2x2 quick toggles, labeled Display
// Brightness & Sound sliders (with named output picker pill), Appearance &
// Wallpaper subpage, and Now Playing. Notifications live with Calendar under
// the clock so this sheet stays compact and predictable.
//
// Runs on WlrLayer.Overlay, so every clickable control uses MouseArea rather
// than TapHandler.
PanelWindow {
    id: sheet

    required property var shell
    // The Notifications scope (used only for Do Not Disturb). Not called
    // `notifications`: inside LazyLoader, same-named bindings self-bind.
    required property var center
    // Hosted on shell.qml so applyProfile survives closing this sheet.
    // Not called `displays`: inside LazyLoader, same-named bindings self-bind.
    required property var displayState
    signal dismissed()

    readonly property var sink: shell.sink
    readonly property var source: shell.source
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

    // "main" | "bluetooth" | "displays" | "audio" | "appearance"
    property string page: "main"
    property real pageSlideFrom: 14
    property bool isClosing: false
    // Power actions need a second click within 3 s.
    property string armed: ""

    readonly property var btDevices: Bluetooth.devices.values
        .filter(d => d.paired || d.bonded)
        .sort(BarLogic.compareBluetoothDevices)
    readonly property var audioOutputs: sheet.page === "audio"
        ? BarLogic.audioEndpoints(Pipewire.nodes.values, PwNodeType.AudioSink,
            sink ? sink.id : null, shell.audioPorts)
        : []
    readonly property var audioInputs: sheet.page === "audio"
        ? BarLogic.audioEndpoints(Pipewire.nodes.values, PwNodeType.AudioSource,
            source ? source.id : null, shell.audioPorts)
        : []

    Component.onCompleted: displayState.refresh()

    function navigateTo(nextPage) {
        if (page === nextPage)
            return;
        pageSlideFrom = nextPage === "main" ? -14 : 14;
        page = nextPage;
        if (nextPage === "audio")
            shell.refreshAudioPorts();
        else if (nextPage === "displays")
            displayState.refresh();
        pageAnim.restart();
    }

    function back() {
        if (page !== "main")
            navigateTo("main");
        else
            close();
    }

    function close() {
        if (isClosing)
            return;
        isClosing = true;
        dismissed();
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

    function displaysSubtitle() {
        const count = displayState.profiles.length;
        if (displayState.activeProfile !== "") {
            return count > 1
                ? displayState.activeProfile + "  ·  " + count + " profiles"
                : displayState.activeProfile;
        }
        if (count > 0)
            return count + (count === 1 ? " profile" : " profiles");
        return displayState.enabledCount
            + (displayState.enabledCount === 1 ? " display" : " displays");
    }

    function selectAudio(node, isOutput) {
        if (isOutput)
            Pipewire.preferredDefaultAudioSink = node;
        else
            Pipewire.preferredDefaultAudioSource = node;
    }

    function isDefaultAudio(node, isOutput) {
        const current = isOutput ? sink : source;
        return !!current && current.id === node.id;
    }

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: 444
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
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    HyprlandFocusGrab {
        windows: [sheet]
        active: true
        onCleared: sheet.close()
    }

    FileView {
        id: rotateFile
        property bool on: false
        path: Quickshell.env("HOME") + "/.local/state/initd/wallpaper-rotate"
        printErrors: false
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

        ParallelAnimation {
            id: pageAnim
            NumberAnimation { target: pageSlide; property: "x"; from: sheet.pageSlideFrom; to: 0; duration: 150; easing.type: Easing.OutCubic }
            NumberAnimation { target: body; property: "opacity"; from: 0.25; to: 1.0; duration: 135; easing.type: Easing.OutCubic }
        }

        focus: true
        Keys.onEscapePressed: sheet.back()

        ColumnLayout {
            id: body

            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 14
            }
            spacing: 0
            transform: Translate { id: pageSlide; x: 0 }

            // =================================================================
            // MAIN PAGE — CLEAR SECTIONED CONTROL CENTER
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "main"
                spacing: 10

                // --- Header: title + clear Lock & Power pills ---
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "Control Center"
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    HeaderPillButton {
                        glyph: "\u{f033e}"
                        label: "Lock"
                        onClicked: sheet.run(["loginctl", "lock-session"])
                    }

                    HeaderPillButton {
                        glyph: "\u{f0425}"
                        label: "Power"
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
                                : powerHover.hovered ? "#22e0788a" : Theme.glassCard
                            border.width: 1
                            border.color: isArmed
                                ? Theme.bad
                                : powerHover.hovered ? "#40e0788a" : Theme.glassInnerRim

                            Behavior on color { ColorAnimation { duration: 110 } }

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

                            HoverHandler { id: powerHover; cursorShape: Qt.PointingHandCursor }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: sheet.power(modelData.id, modelData.command)
                            }
                        }
                    }
                }

                // --- Devices & Displays (equal 50/50 prominence with clear drill-down chevrons) ---
                GroupTitle { text: "DEVICES & DISPLAYS" }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 8
                    uniformCellWidths: true

                    Tile {
                        glyph: sheet.adapter && sheet.adapter.enabled ? "\u{f00af}" : "\u{f00b2}"
                        title: "Bluetooth"
                        detail: BarLogic.bluetoothSummary(
                            !!sheet.adapter,
                            !!sheet.adapter && sheet.adapter.enabled,
                            sheet.btDevices)
                        on: !!sheet.adapter && sheet.adapter.enabled
                        accentColor: Theme.accent
                        expandable: true
                        onClicked: if (sheet.adapter) sheet.adapter.enabled = !sheet.adapter.enabled
                        onExpanded: sheet.navigateTo("bluetooth")
                    }

                    Tile {
                        glyph: "\u{f0379}"
                        title: "Displays"
                        detail: sheet.displaysSubtitle()
                        on: sheet.displayState.activeProfile !== ""
                        accentColor: Theme.accent
                        expandable: true
                        wholeCardExpands: true
                        onExpanded: sheet.navigateTo("displays")
                    }
                }

                // --- Quick Toggles (full titles + explicit On/Off states) ---
                GroupTitle { text: "QUICK TOGGLES" }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 8
                    uniformCellWidths: true

                    Tile {
                        glyph: "\u{f0335}"
                        title: "Night Light"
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
                        title: "Power Mode"
                        detail: sheet.shell.powerProfileName()
                        on: true
                        accentColor: sheet.shell.powerProfileColor()
                        onClicked: sheet.shell.togglePowerProfile()
                    }

                    Tile {
                        glyph: "\u{f0176}"
                        title: "Keep Awake"
                        detail: sheet.shell.keepAwake ? "No auto-lock" : "Off"
                        on: sheet.shell.keepAwake
                        accentColor: Theme.good
                        onClicked: sheet.shell.keepAwake = !sheet.shell.keepAwake
                    }
                }

                // --- Labeled Display Brightness & Sound Sliders ---
                GroupTitle { text: "DISPLAY & SOUND" }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: slidersCol.implicitHeight + 24
                    radius: 16
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    ColumnLayout {
                        id: slidersCol
                        anchors { fill: parent; margins: 12 }
                        spacing: 13

                        LabeledSlider {
                            Layout.fillWidth: true
                            title: sheet.shell.focusedIsPanel
                                ? "Display Brightness"
                                : "External Display (" + sheet.shell.focusedOutput + ")"
                            glyph: "\u{f00df}"
                            value: sheet.shell.backlightValue
                            minimum: 0.02
                            accentColor: Theme.accent
                            onMoved: v => sheet.shell.setBrightness(v)
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 1
                            color: "#12ffffff"
                        }

                        LabeledSlider {
                            Layout.fillWidth: true
                            title: "Sound"
                            actionLabel: sheet.sink
                                ? BarLogic.audioDeviceLabel(sheet.sink, sheet.shell.audioPorts)
                                : "Output"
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
                            onActionClicked: sheet.navigateTo("audio")
                        }
                    }
                }

                // --- Appearance & Wallpaper row ---
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 54
                    radius: 15
                    color: appRowHover.hovered ? Theme.glassCardHover : Theme.glassCard
                    border.width: 1
                    border.color: appRowHover.hovered ? Theme.glassBorder : Theme.glassInnerRim
                    scale: appRowArea.pressed ? 0.985 : 1.0

                    Behavior on color { ColorAnimation { duration: 115; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 11; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            radius: 17
                            color: "#1a8fd6b8"
                            border.width: 1
                            border.color: "#368fd6b8"

                            Text {
                                anchors.centerIn: parent
                                text: "\u{f05cc}"
                                color: Theme.accentAlt
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 17
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: "Appearance & Wallpaper"
                                color: Theme.text
                                font.family: "Inter"
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            Text {
                                text: "Liquid Glass · Background · Rotation"
                                color: Theme.textDim
                                font.family: "Inter"
                                font.pixelSize: 12
                            }
                        }

                        Rectangle {
                            implicitWidth: glassTag.implicitWidth + 14
                            implicitHeight: 24
                            radius: 12
                            color: "#1a8fd6b8"
                            border.width: 1
                            border.color: "#358fd6b8"

                            Text {
                                id: glassTag
                                anchors.centerIn: parent
                                text: Theme.glassLabel
                                color: Theme.accentAlt
                                font.family: "Inter"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 13
                            color: appRowHover.hovered ? "#22ffffff" : "#10ffffff"

                            Text {
                                anchors.centerIn: parent
                                text: "\u{f0142}"
                                color: Theme.textMuted
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 16
                            }
                        }
                    }

                    HoverHandler { id: appRowHover; cursorShape: Qt.PointingHandCursor }
                    MouseArea {
                        id: appRowArea
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: sheet.navigateTo("appearance")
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
                                cache: false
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
                    onBack: sheet.navigateTo("main")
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
                    title: "Displays & Profiles"
                    showSwitch: false
                    onBack: sheet.navigateTo("main")
                }

                SectionLabel { text: "Connected monitors" }

                Repeater {
                    model: sheet.displayState.monitors.filter(m => m.enabled)

                    delegate: ListRow {
                        required property var modelData
                        Layout.fillWidth: true
                        glyph: sheet.displayState.monitorIcon(modelData)
                        label: sheet.displayState.monitorLabel(modelData)
                        tag: sheet.displayState.monitorTag(modelData)
                        interactive: false
                    }
                }

                SectionLabel {
                    text: "Switch display profile"
                    visible: sheet.displayState.profiles.length > 0
                }

                Flickable {
                    Layout.fillWidth: true
                    visible: sheet.displayState.profiles.length > 0
                    implicitHeight: Math.min(profilesCol.implicitHeight, 320)
                    contentHeight: profilesCol.implicitHeight
                    clip: true
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: profilesCol
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: sheet.displayState.profiles

                            delegate: ListRow {
                                required property var modelData
                                width: profilesCol.width
                                glyph: "\u{f0379}"
                                label: modelData.name
                                tag: modelData.active
                                    ? "Active  ·  " + sheet.displayState.profileTag(modelData)
                                    : sheet.displayState.profileTag(modelData)
                                highlighted: modelData.active
                                onClicked: {
                                    sheet.displayState.applyProfile(modelData.name);
                                    sheet.close();
                                }
                            }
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

            // =================================================================
            // SOUND OUTPUT & INPUT SUBPAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "audio"
                spacing: 6

                PageHeader {
                    title: "Sound Output & Input"
                    showSwitch: false
                    onBack: sheet.navigateTo("main")
                }

                SectionLabel { text: "Output" }

                Flickable {
                    Layout.fillWidth: true
                    implicitHeight: Math.min(audioListCol.implicitHeight, 400)
                    contentHeight: audioListCol.implicitHeight
                    clip: true
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: audioListCol
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: sheet.audioOutputs

                            delegate: ListRow {
                                required property var modelData
                                width: audioListCol.width
                                glyph: BarLogic.audioDeviceIcon(modelData.name, true)
                                label: BarLogic.audioDeviceLabel(modelData, sheet.shell.audioPorts)
                                tag: BarLogic.deviceKind(modelData.name)
                                highlighted: sheet.isDefaultAudio(modelData, true)
                                onClicked: sheet.selectAudio(modelData, true)
                            }
                        }

                        SectionLabel {
                            width: audioListCol.width
                            text: "Input"
                            visible: sheet.audioInputs.length > 0
                        }

                        Repeater {
                            model: sheet.audioInputs

                            delegate: ListRow {
                                required property var modelData
                                width: audioListCol.width
                                glyph: BarLogic.audioDeviceIcon(modelData.name, false)
                                label: BarLogic.audioDeviceLabel(modelData, sheet.shell.audioPorts)
                                tag: BarLogic.deviceKind(modelData.name)
                                highlighted: sheet.isDefaultAudio(modelData, false)
                                onClicked: sheet.selectAudio(modelData, false)
                            }
                        }
                    }
                }
            }

            // =================================================================
            // APPEARANCE & WALLPAPER SUBPAGE
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                visible: sheet.page === "appearance"
                spacing: 8

                PageHeader {
                    title: "Appearance & Wallpaper"
                    showSwitch: false
                    onBack: sheet.navigateTo("main")
                }

                SectionLabel { text: "Liquid Glass" }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: glassCardCol.implicitHeight + 24
                    radius: 15
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    ColumnLayout {
                        id: glassCardCol
                        anchors { fill: parent; margins: 12 }
                        spacing: 11

                        LabeledSlider {
                            Layout.fillWidth: true
                            title: "Glass Translucency"
                            glyph: "\u{f05cc}"
                            value: Theme.glassIntensity
                            minimum: 0.0
                            accentColor: Theme.accentAlt
                            valueLabel: Theme.glassLabel
                            onGlyphClicked: sheet.shell.cycleGlassPreset()
                            onMoved: v => sheet.shell.setGlassIntensity(v)
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: BarLogic.GLASS_PRESETS

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool active: Theme.glassLabel === modelData.label

                                    Layout.fillWidth: true
                                    implicitHeight: 30
                                    radius: 10
                                    color: active
                                        ? "#268fd6b8"
                                        : presetHover.hovered ? "#1effffff" : "#0effffff"
                                    border.width: 1
                                    border.color: active
                                        ? "#588fd6b8"
                                        : presetHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

                                    Behavior on color { ColorAnimation { duration: 100 } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: active ? Theme.accentAlt : Theme.textMuted
                                        font.family: "Inter"
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }

                                    HoverHandler { id: presetHover; cursorShape: Qt.PointingHandCursor }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: sheet.shell.setGlassIntensity(modelData.value)
                                    }
                                }
                            }
                        }
                    }
                }

                SectionLabel { text: "Wallpaper" }

                ListRow {
                    Layout.fillWidth: true
                    glyph: "\u{f0e09}"
                    label: "Choose wallpaper…"
                    tag: "Browse collections"
                    onClicked: sheet.run(["node", Quickshell.env("HOME") + "/.config/wallpaper.mjs", "pick"])
                }

                ListRow {
                    Layout.fillWidth: true
                    glyph: "\u{f04ad}"
                    label: "Next in collection"
                    onClicked: sheet.run(["node", Quickshell.env("HOME") + "/.config/wallpaper.mjs", "next"])
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 48
                    radius: 13
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    RowLayout {
                        anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                        spacing: 10

                        Text {
                            Layout.preferredWidth: 22
                            horizontalAlignment: Text.AlignHCenter
                            text: "\u{f0456}"
                            color: rotateFile.on ? Theme.accent : Theme.textMuted
                            font.family: "FiraCode Nerd Font"
                            font.pixelSize: 18
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "Hourly rotation"
                            color: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 14
                            font.weight: Font.Medium
                        }

                        ToggleSwitch {
                            on: rotateFile.on
                            onToggled: {
                                rotateFile.on = !rotateFile.on;
                                Quickshell.execDetached([
                                    "node",
                                    Quickshell.env("HOME") + "/.config/wallpaper.mjs",
                                    "rotation",
                                    rotateFile.on ? "on" : "off",
                                ]);
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // COMPONENTS
    // =========================================================================

    component GroupTitle: Text {
        Layout.fillWidth: true
        Layout.topMargin: 2
        Layout.bottomMargin: -4
        leftPadding: 4
        color: Theme.textDim
        font.family: "Inter"
        font.pixelSize: 11
        font.weight: Font.DemiBold
        font.letterSpacing: 0.7
    }

    component HeaderPillButton: Rectangle {
        id: hpbtn
        property string glyph: ""
        property string label: ""
        property bool active: false
        property bool destructive: false
        signal clicked()

        implicitWidth: hpRow.implicitWidth + 18
        implicitHeight: 30
        radius: 15
        color: active
            ? (destructive ? "#2be0788a" : "#268cc8f2")
            : hpHover.hovered
                ? (destructive ? "#20e0788a" : "#1effffff")
                : "#10ffffff"
        border.width: 1
        border.color: active
            ? (destructive ? "#50e0788a" : "#488cc8f2")
            : (hpHover.hovered ? "#28ffffff" : "#16ffffff")

        Behavior on color { ColorAnimation { duration: 90 } }

        Row {
            id: hpRow
            anchors.centerIn: parent
            spacing: 5

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: hpbtn.glyph
                color: hpbtn.active && hpbtn.destructive ? Theme.bad : Theme.text
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 14
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: hpbtn.label
                color: hpbtn.active && hpbtn.destructive ? Theme.bad : Theme.textMuted
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }

        HoverHandler { id: hpHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: hpbtn.clicked()
        }
    }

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

    // Clear Control Center tile: circular icon badge, full title, live status
    // subtitle, and optional framed chevron button for detail pages.
    component Tile: Rectangle {
        id: tile
        property string glyph: ""
        property string title: ""
        property string detail: ""
        property bool on: false
        property bool expandable: false
        property bool wholeCardExpands: false
        property color accentColor: Theme.accent
        signal clicked()
        signal expanded()

        Layout.fillWidth: true
        implicitHeight: 60
        radius: 15
        color: on
            ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, tileHover.hovered ? 0.24 : 0.16)
            : (tileHover.hovered ? Theme.glassCardHover : Theme.glassCard)
        border.width: 1
        border.color: on
            ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, tileHover.hovered ? 0.56 : 0.36)
            : (tileHover.hovered ? Theme.glassBorder : Theme.glassInnerRim)
        scale: tileArea.pressed ? 0.97 : 1.0
        clip: true

        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on border.color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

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
            anchors { fill: parent; leftMargin: 10; rightMargin: tile.expandable ? 36 : 10 }
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 34
                radius: 17
                color: tile.on ? tile.accentColor : "#18ffffff"
                border.width: tile.on ? 1 : 0
                border.color: "#55ffffff"

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: tile.glyph
                    color: tile.on ? Theme.onAccent : Theme.textMuted
                    font.family: "FiraCode Nerd Font"
                    font.pixelSize: 17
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
            onClicked: tile.wholeCardExpands ? tile.expanded() : tile.clicked()
        }

        // Clearly framed chevron affordance for expandable cards.
        Rectangle {
            visible: tile.expandable
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: 7 }
            width: 26
            height: 26
            radius: 13
            color: chevronArea.containsMouse ? "#2cffffff" : "#14ffffff"
            border.width: 1
            border.color: chevronArea.containsMouse ? "#38ffffff" : "#1cffffff"

            Behavior on color { ColorAnimation { duration: 100 } }

            Text {
                anchors.centerIn: parent
                text: "\u{f0142}"
                color: tile.on || chevronArea.containsMouse ? Theme.text : Theme.textMuted
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 16
            }

            MouseArea {
                id: chevronArea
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

        ToggleSwitch {
            visible: header.showSwitch
            on: header.on
            onToggled: header.toggled()
        }
    }

    component ListRow: Rectangle {
        id: row
        property string glyph: ""
        property string label: ""
        property string tag: ""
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
                visible: row.highlighted
                Layout.preferredWidth: 18
                horizontalAlignment: Text.AlignHCenter
                text: "\u{f012c}"
                color: Theme.accent
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 16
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

    // Labeled Control Center slider: clear title + optional named device pill
    // + right-aligned percentage above a macOS Liquid Glass capsule track.
    component LabeledSlider: ColumnLayout {
        id: slider
        property string title: ""
        property string actionLabel: ""
        property string glyph: ""
        property real value: 0
        property real minimum: 0
        property bool muted: false
        property color accentColor: Theme.accent
        property string valueLabel: ""
        signal moved(real v)
        signal glyphClicked()
        signal actionClicked()

        readonly property real clamped: Math.max(0, Math.min(1, value))
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: slider.title
                color: Theme.text
                font.family: "Inter"
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Rectangle {
                visible: slider.actionLabel !== ""
                implicitWidth: Math.min(185, actRow.implicitWidth + 14)
                implicitHeight: 22
                radius: 11
                color: actHover.hovered ? "#288cc8f2" : "#188cc8f2"
                border.width: 1
                border.color: actHover.hovered ? "#588cc8f2" : "#348cc8f2"

                Behavior on color { ColorAnimation { duration: 100 } }

                Row {
                    id: actRow
                    anchors.centerIn: parent
                    spacing: 3

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, 148)
                        text: slider.actionLabel
                        elide: Text.ElideRight
                        color: Theme.accent
                        font.family: "Inter"
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u{f0142}"
                        color: Theme.accent
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 13
                    }
                }

                HoverHandler { id: actHover; cursorShape: Qt.PointingHandCursor }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: slider.actionClicked()
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: slider.valueLabel !== ""
                    ? slider.valueLabel
                    : (slider.muted ? "Muted" : Math.round(slider.clamped * 100) + "%")
                color: slider.muted ? Theme.textDim : Theme.textMuted
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 9

            Rectangle {
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                radius: 13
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

            Item {
                id: track
                Layout.fillWidth: true
                implicitHeight: 22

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
        }
    }
}
