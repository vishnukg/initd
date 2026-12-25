import QtQuick
import QtQuick.Layouts

// One row in a bar dropdown: elevated glass card matching DockerMenu.qml with
// icon · label · pill tag · checkmark. Used by AudioMenu (quick settings pages
// have their own ListRow).
Item {
    id: root

    property string icon: ""
    property string label: ""
    property string tag: ""
    property bool checked: false
    property bool interactive: true
    signal activated()

    height: 48

    Rectangle {
        anchors.fill: parent
        radius: 13
        color: root.checked
            ? (rowHover.hovered ? "#308cc8f2" : "#228cc8f2")
            : (rowHover.hovered ? Theme.glassCardHover : Theme.glassCard)
        border.width: 1
        border.color: root.checked
            ? "#588cc8f2"
            : (rowHover.hovered ? Theme.glassBorder : Theme.glassInnerRim)

        Behavior on color {
            ColorAnimation { duration: 110; easing.type: Easing.OutCubic }
        }
    }

    RowLayout {
        anchors {
            fill: parent
            leftMargin: 11
            rightMargin: 11
        }
        spacing: 10

        Text {
            Layout.preferredWidth: 22
            horizontalAlignment: Text.AlignHCenter
            text: root.icon
            color: root.checked ? Theme.accent : Theme.textMuted
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 19
        }

        Text {
            Layout.fillWidth: true
            text: root.label
            color: root.checked ? Theme.text : Theme.textMuted
            elide: Text.ElideRight
            font.family: "Inter"
            font.pixelSize: 15
            font.weight: root.checked ? Font.DemiBold : Font.Medium
        }

        Rectangle {
            visible: root.tag !== ""
            implicitWidth: tagLabel.implicitWidth + 14
            implicitHeight: 22
            radius: 11
            color: root.checked ? "#248cc8f2" : "#12ffffff"

            Text {
                id: tagLabel
                anchors.centerIn: parent
                text: root.tag
                color: root.checked ? Theme.accent : Theme.textDim
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }

        Text {
            visible: root.checked
            Layout.preferredWidth: 18
            horizontalAlignment: Text.AlignHCenter
            text: "\u{f012c}"
            color: Theme.accent
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 17
        }
    }

    HoverHandler {
        id: rowHover
        enabled: root.interactive
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        enabled: root.interactive
        onTapped: root.activated()
    }
}
