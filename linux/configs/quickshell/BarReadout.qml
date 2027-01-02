import QtQuick

// An icon and its number inside a BarCapsule (CPU, memory, disk).
Row {
    id: root

    property string icon: ""
    property int iconSize: 21
    property string text: ""
    property color color: Theme.text

    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    spacing: 7

    Text {
        width: root.iconSize
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        color: root.color
        font.family: "FiraCode Nerd Font"
        font.pixelSize: root.iconSize
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.color
        font.family: "Inter"
        font.pixelSize: 17
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
    }
}
