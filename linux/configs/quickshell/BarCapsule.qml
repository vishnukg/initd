import QtQuick

// A recessed capsule on the bar (system readouts, clock): the workspace pills'
// 30 px height and radius, lit while its menu is open. Its children sit in one
// centred row.
Rectangle {
    id: root

    property bool active: false
    property bool suppressTooltip: false
    property int horizontalPadding: 12
    property alias spacing: row.spacing
    property string tooltipTitle: ""
    property string tooltipBody: ""
    default property alias content: row.data
    signal clicked()
    signal secondaryClicked()

    implicitWidth: row.implicitWidth + horizontalPadding * 2
    implicitHeight: 30
    radius: 15
    color: active ? "#28ffffff" : (hover.hovered ? Theme.glassCardHover : "#0cffffff")
    border.width: 1
    border.color: active || hover.hovered ? Theme.glassBorder : "#16ffffff"
    scale: primaryTap.pressed ? 0.96 : 1.0

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
    Behavior on border.color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

    Row {
        id: row
        anchors.centerIn: parent
    }

    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        id: primaryTap
        acceptedButtons: Qt.LeftButton
        onTapped: root.clicked()
    }

    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: root.secondaryClicked()
    }

    BarTooltip {
        anchorItem: root
        title: root.tooltipTitle
        body: root.tooltipBody
        active: hover.hovered && !primaryTap.pressed && !root.suppressTooltip
    }
}
