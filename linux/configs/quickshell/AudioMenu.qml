import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Pipewire
import "bar-logic.mjs" as BarLogic

// Audio dropdown anchored to the bar's sound item: quick volume slider, mute
// badge, and output/input device cards. Hosted inside shell.qml's LazyLoader so
// PipeWire node filtering and sorting only run while the popup is open.
BarMenu {
    id: root

    required property var shell

    readonly property var sink: shell.sink
    readonly property var source: shell.source
    readonly property var outputs: BarLogic.audioEndpoints(
        Pipewire.nodes.values, PwNodeType.AudioSink, sink ? sink.id : null, shell.audioPorts)
    readonly property var inputs: BarLogic.audioEndpoints(
        Pipewire.nodes.values, PwNodeType.AudioSource, source ? source.id : null, shell.audioPorts)
    readonly property bool hasAudio: !!(root.sink && root.sink.audio)
    readonly property bool isMuted: root.hasAudio && root.sink.audio.muted
    readonly property real volume: root.hasAudio ? Math.max(0, Math.min(1, root.sink.audio.volume)) : 0

    menuWidth: 396
    maxHeight: 620
    contentHeight: menuColumn.implicitHeight

    Component.onCompleted: shell.refreshAudioPorts()

    function isDefault(node, isOutput) {
        const current = isOutput ? root.sink : root.source;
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

    Flickable {
        anchors.fill: parent
        contentHeight: menuColumn.implicitHeight
        clip: true
        interactive: contentHeight > height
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
                    color: root.isMuted ? Theme.textDisabled : Theme.accent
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

                Item { Layout.fillWidth: true }

                // Clickable mute / volume pill badge
                Rectangle {
                    visible: root.hasAudio
                    implicitWidth: muteRow.implicitWidth + 16
                    implicitHeight: 28
                    radius: 14
                    color: root.isMuted
                        ? (muteHover.hovered ? "#30e0788a" : "#20e0788a")
                        : (muteHover.hovered ? "#2e8cc8f2" : "#208cc8f2")
                    border.width: 1
                    border.color: root.isMuted ? "#44e0788a" : "#448cc8f2"

                    Behavior on color { ColorAnimation { duration: 100 } }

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

                    HoverHandler { id: muteHover; cursorShape: Qt.PointingHandCursor }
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
                height: visible ? 42 : 0
                radius: 13
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.glassInnerRim

                Item {
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 10
                        topMargin: 10
                        bottomMargin: 10
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: height / 2
                        color: "#1cffffff"
                        border.width: 1
                        border.color: Theme.glassInnerRim
                        clip: true

                        Rectangle {
                            id: volFill
                            height: parent.height
                            radius: height / 2
                            width: Math.max(height, parent.width * root.volume)
                            color: root.isMuted ? Theme.textDisabled : Theme.accent
                            Behavior on width { NumberAnimation { duration: 65; easing.type: Easing.OutCubic } }

                            Rectangle {
                                anchors.fill: parent
                                radius: parent.radius
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "#42ffffff" }
                                    GradientStop { position: 0.6; color: "transparent" }
                                    GradientStop { position: 1.0; color: "#14000000" }
                                }
                            }
                        }

                        Rectangle {
                            width: parent.height - 4
                            height: parent.height - 4
                            radius: height / 2
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(2, Math.min(parent.width - width - 2, volFill.width - width - 2))
                            color: "#f6f9ff"
                            border.width: 1
                            border.color: "#44000000"
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        function apply(x) { root.setVolume(x / width); }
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
                        icon: BarLogic.audioDeviceIcon(modelData.name, true)
                        label: BarLogic.audioDeviceLabel(modelData, root.shell.audioPorts)
                        tag: BarLogic.deviceKind(modelData.name)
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
                        icon: BarLogic.audioDeviceIcon(modelData.name, false)
                        label: BarLogic.audioDeviceLabel(modelData, root.shell.audioPorts)
                        tag: BarLogic.deviceKind(modelData.name)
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
