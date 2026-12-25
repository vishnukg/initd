import QtQuick
import Quickshell

// Hover label for a bar item. It hangs just under the bar, never takes focus
// and is never an interaction target, so the pointer leaving the item is all
// that is needed to dismiss it — unlike the click-through popups, which the
// tray menus and the calendar still use because those are things to act on.
Scope {
    id: root

    required property var anchorItem
    required property var barWindow
    property string title: ""
    property string body: ""
    property bool active: false
    property bool shown: false

    // Transparent strip between the bar and the bubble. It is part of the
    // popup window rather than an anchor offset so the gap cannot land the
    // window under the pointer and fight the hover state that opened it.
    readonly property int gap: 6

    onActiveChanged: {
        if (active && (title !== "" || body !== "")) {
            delay.restart();
        } else {
            delay.stop();
            shown = false;
        }
    }

    Timer {
        id: delay
        interval: 220
        onTriggered: root.shown = true
    }

    LazyLoader {
        active: root.shown

        PopupWindow {
            id: popup

            visible: true
            color: "transparent"
            implicitWidth: bubble.implicitWidth
            implicitHeight: bubble.implicitHeight + root.gap

            Component.onCompleted: enterAnim.restart()

            anchor {
                window: root.barWindow
                item: root.anchorItem
                edges: Edges.Bottom
                gravity: Edges.Bottom
                adjustment: PopupAdjustment.SlideX | PopupAdjustment.FlipY
            }

            ParallelAnimation {
                id: enterAnim
                NumberAnimation { target: bubble; property: "opacity"; from: 0; to: 1; duration: 110; easing.type: Easing.OutCubic }
                NumberAnimation { target: bubble; property: "scale"; from: 0.96; to: 1.0; duration: 125; easing.type: Easing.OutCubic }
                NumberAnimation { target: bubble; property: "y"; from: root.gap - 4; to: root.gap; duration: 125; easing.type: Easing.OutCubic }
            }

            GlassSurface {
                id: bubble

                y: root.gap
                width: parent.width
                height: parent.height - root.gap
                implicitWidth: column.implicitWidth + 24
                implicitHeight: column.implicitHeight + 16
                radius: 14
                transformOrigin: Item.Top

                Column {
                    id: column

                    anchors.centerIn: parent
                    spacing: 3

                    Text {
                        visible: root.title !== ""
                        text: root.title
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    Text {
                        visible: root.body !== ""
                        text: root.body
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 14
                        font.weight: Font.Medium
                        lineHeight: 1.25
                    }
                }
            }
        }
    }
}
