import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "bar-logic.mjs" as BarLogic

// Audio dropdown anchored to the bar's sound item: quick volume slider, mute
// badge, and output/input device cards matching DockerMenu.qml's frosted card
// visual language.
Scope {
    id: root

    required property var anchorItem
    required property var barWindow
    // The default sink, already bound by shell.qml's PwObjectTracker, so
    // `audio.muted` here is live rather than a stale registry value.
    required property var sink

    readonly property var outputs: root.endpoints(true)
    readonly property var inputs: root.endpoints(false)
    readonly property bool hasAudio: !!(root.sink && root.sink.audio)
    readonly property bool isMuted: root.hasAudio && root.sink.audio.muted
    readonly property real volume: root.hasAudio ? Math.max(0, Math.min(1, root.sink.audio.volume)) : 0

    // ALSA port name -> { attached: bool, name: string }, e.g.
    // { HDMI1: { attached: true, name: "Beyond TV" } }. Empty until
    // portProcess has run, which is why every lookup below fails open: an
    // endpoint the map says nothing about is shown, never hidden.
    property var ports: ({})

    function open() {
        // Monitors come and go without the sink nodes changing -- all three
        // HDMI sinks exist whether or not anything is plugged into them -- so
        // there is no PipeWire signal to hang this off. Re-read on open, which
        // is the only moment the ports are actually looked at.
        if (!portProcess.running)
            portProcess.running = true;
        popup.visible = true;
    }

    function close() {
        popup.visible = false;
    }

    // Pipewire.nodes carries everything the graph knows about: per-application
    // streams, the two halves of every filter chain, video nodes. A device
    // picker wants endpoints only, so match the composite AudioSink/AudioSource
    // flags (a duplex device carries both and shows up in both lists) and drop
    // anything flagged as a stream.
    function endpoints(wantSink) {
        const wanted = wantSink ? PwNodeType.AudioSink : PwNodeType.AudioSource;
        const nodes = Pipewire.nodes.values;
        const result = [];
        for (let index = 0; index < nodes.length; index++) {
            const node = nodes[index];
            if (node.isStream || (node.type & wanted) !== wanted)
                continue;
            // An empty port is a dead row -- there is no display on the other
            // end of it to send audio to. The current default is kept
            // regardless, so the checkmark always has somewhere to sit even if
            // the display it points at has just been unplugged.
            if (!root.isAttached(node) && !root.isDefault(node, wantSink))
                continue;
            result.push(node);
        }
        // Built-in hardware first and virtual endpoints last, with the kinds
        // clustered in between, so the laptop's own speaker/mic keeps a stable
        // position no matter what is plugged in or paired at the time.
        result.sort(function (a, b) {
            const rank = root.kindRank(a) - root.kindRank(b);
            if (rank !== 0)
                return rank;
            return root.deviceLabel(a).localeCompare(root.deviceLabel(b));
        });
        return result;
    }

    function deviceKind(node) {
        return BarLogic.deviceKind(node.name);
    }

    function kindRank(node) {
        return BarLogic.kindRank(node.name);
    }

    function deviceIcon(node, isOutput) {
        switch (root.deviceKind(node)) {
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

    function deviceLabel(node) {
        if (!node)
            return "Unknown";
        const display = root.displayName(node);
        if (display !== "")
            return display;
        return node.nickname || node.description || node.name;
    }

    function portFor(node) {
        const match = /__(.+?)__/.exec(node.name || "");
        if (!match)
            return null;
        return root.ports[match[1]] || null;
    }

    function displayName(node) {
        const port = root.portFor(node);
        return port ? port.name : "";
    }

    function isAttached(node) {
        const port = root.portFor(node);
        return port ? port.attached : true;
    }

    function isDefault(node, isOutput) {
        const current = isOutput ? Pipewire.defaultAudioSink : Pipewire.defaultAudioSource;
        return !!current && current.id === node.id;
    }

    function selectDevice(node, isOutput) {
        if (isOutput)
            Pipewire.preferredDefaultAudioSink = node;
        else
            Pipewire.preferredDefaultAudioSource = node;
        root.close();
    }

    function setVolume(fraction) {
        if (!root.hasAudio)
            return;
        root.sink.audio.muted = false;
        root.sink.audio.volume = Math.max(0, Math.min(1, fraction));
    }

    Process {
        id: portProcess

        command: [Quickshell.env("HOME") + "/.config/audio-ports.mjs"]

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const ports = JSON.parse(text);
                    root.ports = ports && typeof ports === "object" && !Array.isArray(ports) ? ports : {};
                } catch (error) {
                    root.ports = {};
                }
            }
        }
    }

    Component.onCompleted: portProcess.running = true

    PopupWindow {
        id: popup

        visible: false
        color: "transparent"
        grabFocus: true
        implicitWidth: 396
        implicitHeight: Math.min(menuColumn.implicitHeight + 24, 640)

        onVisibleChanged: {
            if (visible) {
                cardRoot.opacity = 0;
                cardRoot.y = -4;
                enterAnim.restart();
            }
        }

        anchor {
            window: root.barWindow
            item: root.anchorItem
            edges: Edges.Top
            gravity: Edges.Top
            adjustment: PopupAdjustment.SlideX | PopupAdjustment.FlipY
        }

        ParallelAnimation {
            id: enterAnim
            NumberAnimation { target: cardRoot; property: "opacity"; from: 0; to: 1; duration: 120; easing.type: Easing.OutCubic }
            NumberAnimation { target: cardRoot; property: "y"; from: -4; to: 0; duration: 130; easing.type: Easing.OutCubic }
        }

        Rectangle {
            id: cardRoot
            width: parent.width
            height: parent.height
            color: Theme.menu
            border.width: 1
            border.color: "#24ffffff"
            radius: 16

            focus: true
            Keys.onEscapePressed: root.close()

            Flickable {
                anchors.fill: parent
                anchors.margins: 12
                contentHeight: menuColumn.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: menuColumn

                    width: parent.width
                    spacing: 10

                    // --- Header ---
                    RowLayout {
                        width: parent.width
                        spacing: 8

                        Text {
                            text: root.isMuted ? "\u{f075f}" : "\u{f057e}"
                            color: root.isMuted ? Theme.textDisabled : Theme.text
                            font.family: "FiraCode Nerd Font"
                            font.pixelSize: 22
                        }

                        Text {
                            text: "Audio"
                            color: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                        }

                        Item {
                            Layout.fillWidth: true
                        }

                        // Clickable mute / volume pill badge
                        Rectangle {
                            visible: root.hasAudio
                            implicitWidth: muteRow.implicitWidth + 16
                            implicitHeight: 28
                            radius: 14
                            color: root.isMuted
                                ? (muteHover.hovered ? "#30e0788a" : "#20e0788a")
                                : (muteHover.hovered ? "#2affffff" : "#1cffffff")
                            border.width: 1
                            border.color: root.isMuted ? "#44e0788a" : "#30ffffff"

                            Behavior on color {
                                ColorAnimation { duration: 100 }
                            }

                            Row {
                                id: muteRow
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.isMuted ? "\u{f075f}" : "\u{f057e}"
                                    color: root.isMuted ? Theme.bad : Theme.text
                                    font.family: "FiraCode Nerd Font"
                                    font.pixelSize: 15
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.isMuted ? "Muted" : Math.round(root.volume * 100) + "%"
                                    color: root.isMuted ? Theme.bad : Theme.text
                                    font.family: "Inter"
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    font.features: { "tnum": 1 }
                                }
                            }

                            HoverHandler {
                                id: muteHover
                                cursorShape: Qt.PointingHandCursor
                            }

                            TapHandler {
                                onTapped: {
                                    if (root.hasAudio)
                                        root.sink.audio.muted = !root.sink.audio.muted;
                                }
                            }
                        }
                    }

                    // --- Inline volume slider card ---
                    Rectangle {
                        visible: root.hasAudio
                        width: parent.width
                        height: visible ? 40 : 0
                        radius: 11
                        color: "#0bffffff"
                        border.width: 1
                        border.color: "#10ffffff"

                        Item {
                            id: sliderTrack
                            anchors {
                                fill: parent
                                leftMargin: 10
                                rightMargin: 10
                                topMargin: 9
                                bottomMargin: 9
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: height / 2
                                color: "#1cffffff"

                                Rectangle {
                                    height: parent.height
                                    radius: height / 2
                                    width: Math.max(height, parent.width * root.volume)
                                    color: root.isMuted ? Theme.textDisabled : Theme.text
                                    Behavior on width { NumberAnimation { duration: 60; easing.type: Easing.OutCubic } }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                function apply(x) {
                                    root.setVolume(x / width);
                                }
                                onPressed: function (mouse) { apply(mouse.x); }
                                onPositionChanged: function (mouse) { if (pressed) apply(mouse.x); }
                            }
                        }
                    }

                    // --- Output section ---
                    RowLayout {
                        width: parent.width
                        spacing: 6

                        Text {
                            text: "Output"
                            color: Theme.textDim
                            font.family: "Inter"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            implicitWidth: outCount.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: "#12ffffff"

                            Text {
                                id: outCount
                                anchors.centerIn: parent
                                text: String(root.outputs.length)
                                color: Theme.textDim
                                font.family: "Inter"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    Column {
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: root.outputs

                            delegate: MenuRow {
                                required property var modelData
                                width: menuColumn.width
                                icon: root.deviceIcon(modelData, true)
                                label: root.deviceLabel(modelData)
                                tag: root.deviceKind(modelData)
                                checked: root.isDefault(modelData, true)
                                onActivated: root.selectDevice(modelData, true)
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: "#18ffffff"
                    }

                    // --- Input section ---
                    RowLayout {
                        width: parent.width
                        spacing: 6

                        Text {
                            text: "Input"
                            color: Theme.textDim
                            font.family: "Inter"
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            implicitWidth: inCount.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: "#12ffffff"

                            Text {
                                id: inCount
                                anchors.centerIn: parent
                                text: String(root.inputs.length)
                                color: Theme.textDim
                                font.family: "Inter"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    Column {
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: root.inputs

                            delegate: MenuRow {
                                required property var modelData
                                width: menuColumn.width
                                icon: root.deviceIcon(modelData, false)
                                label: root.deviceLabel(modelData)
                                tag: root.deviceKind(modelData)
                                checked: root.isDefault(modelData, false)
                                onActivated: root.selectDevice(modelData, false)
                            }
                        }
                    }

                    Text {
                        visible: root.inputs.length === 0
                        width: parent.width
                        height: visible ? 28 : 0
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: "No input devices"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
