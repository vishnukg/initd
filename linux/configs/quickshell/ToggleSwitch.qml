import QtQuick

// On/off switch in a page or dropdown header (quick settings pages, WifiMenu).
// A MouseArea, not a TapHandler: taps never fire on the Overlay layer.
Rectangle {
    id: root

    property bool on: false
    signal toggled()

    implicitWidth: 44
    implicitHeight: 24
    radius: 12
    color: root.on ? Theme.accent : "#24ffffff"

    Behavior on color { ColorAnimation { duration: 95 } }

    Rectangle {
        width: 18
        height: 18
        radius: 9
        y: 3
        x: root.on ? parent.width - width - 3 : 3
        color: root.on ? Theme.onAccent : Theme.textMuted
        Behavior on x { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }
}
