import QtQuick
import Quickshell
import Quickshell.Wayland

// On-screen indicator for volume, microphone and brightness: a frosted pill
// top right, centred under the bar's quick settings button (shell.qml works
// out rightMargin), with an icon, a level bar and the percentage. shell.qml
// creates it through a LazyLoader only while a level is changing and drops it
// 1.5 s after the last change, so at rest it does not exist at all.
PanelWindow {
    id: osd

    // "volume" | "mic" | "brightness"
    property string kind: "volume"
    property real value: 0
    property bool muted: false
    property real rightMargin: 10

    readonly property color accentColor: {
        if (kind === "mic")
            return muted ? Theme.bad : Theme.good;
        return muted ? Theme.textDim : Theme.accent;
    }

    readonly property string glyph: {
        if (kind === "brightness")
            return value < 0.34 ? "\u{f00de}" : value < 0.67 ? "\u{f00df}" : "\u{f00e0}";
        if (kind === "mic")
            return muted ? "\u{f036d}" : "\u{f036c}";
        if (muted || value <= 0)
            return "\u{f075f}";
        return value < 0.34 ? "\u{f057f}" : value < 0.67 ? "\u{f0580}" : "\u{f057e}";
    }
    readonly property string label: kind === "mic"
        ? (muted ? "Microphone off" : "Microphone on")
        : muted ? "Muted" : Math.round(value * 100) + "%"

    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: 320
    implicitHeight: 64

    anchors {
        top: true
        right: true
    }

    margins {
        // Just under the bar (4 + 39), like the quick settings sheet.
        top: 52
        right: osd.rightMargin
    }

    WlrLayershell.namespace: "quickshell-osd"
    WlrLayershell.layer: WlrLayer.Overlay

    GlassSurface {
        id: pill
        anchors.fill: parent
        radius: height / 2
        transformOrigin: Item.Top

        Component.onCompleted: osdEnterAnim.restart()

        ParallelAnimation {
            id: osdEnterAnim
            NumberAnimation { target: pill; property: "opacity"; from: 0; to: 1; duration: 115; easing.type: Easing.OutCubic }
            NumberAnimation { target: pill; property: "scale"; from: 0.94; to: 1.0; duration: 145; easing.type: Easing.OutCubic }
        }

        Row {
            anchors.centerIn: parent
            spacing: 14

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: osd.glyph
                color: osd.accentColor
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 24
            }

            // The level; the mic indicator is on/off only.
            Rectangle {
                visible: osd.kind !== "mic"
                anchors.verticalCenter: parent.verticalCenter
                width: 170
                height: 8
                radius: 4
                color: "#22ffffff"
                border.width: 1
                border.color: Theme.glassInnerRim
                clip: true

                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, osd.value))
                    height: parent.height
                    radius: 4
                    color: osd.accentColor
                    Behavior on width { NumberAnimation { duration: 85; easing.type: Easing.OutCubic } }

                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "#44ffffff" }
                            GradientStop { position: 1.0; color: "transparent" }
                        }
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: osd.kind === "mic" ? implicitWidth : 52
                text: osd.label
                color: Theme.text
                font.family: "Inter"
                font.pixelSize: 15
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }
    }
}
