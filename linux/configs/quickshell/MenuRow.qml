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
        radius: 11
        color: root.checked
            ? (rowHover.hovered ? "#2bffffff" : "#20ffffff")
            : (rowHover.hovered ? "#16ffffff" : "#0bffffff")
        border.width: 1
        border.color: root.checked
            ? "#42ffffff"
            : (rowHover.hovered ? "#1effffff" : "#10ffffff")

        Behavior on color {
            ColorAnimation { duration: 100 }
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
            color: root.checked ? Theme.text : Theme.textMuted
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
            color: root.checked ? "#22ffffff" : "#12ffffff"

            Text {
                id: tagLabel
                anchors.centerIn: parent
                text: root.tag
                color: root.checked ? Theme.text : Theme.textDim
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
            color: Theme.text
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
