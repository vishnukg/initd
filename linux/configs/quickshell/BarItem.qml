import QtQuick

Rectangle {
    id: root

    property string text: ""
    property string icon: ""
    // A drawn icon in place of the `icon` glyph (WifiIcon.qml).
    property Component drawnIcon: null
    property color foreground: Theme.text
    // Optional distinct icon tint (defaults to foreground).
    property color iconColor: foreground
    property color background: "transparent"
    property bool active: false
    property bool suppressTooltip: false
    property bool clickable: false
    property bool secondaryClickable: false
    property int horizontalPadding: 10
    property int iconSize: 21
    // Icon-to-text gap. Glyphs sit in a square box of iconSize, so a narrow
    // one (battery) carries wide side bearings and a full-width one
    // (brightness) none; items override this to keep crisp breathing room
    // between ink and number.
    property int iconSpacing: 7
    property var barWindow: null
    property string tooltipTitle: ""
    property string tooltipBody: ""
    signal clicked()
    signal secondaryClicked()

    implicitWidth: content.implicitWidth + horizontalPadding * 2
    implicitHeight: 30
    radius: 15
    color: root.active
        ? "#26ffffff"
        : (hover.hovered ? Theme.glassCardHover : background)
    border.width: root.active || hover.hovered ? 1 : 0
    border.color: Theme.glassBorder
    scale: primaryTap.pressed ? 0.95 : 1.0

    Behavior on color {
        ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
    }

    Behavior on scale {
        NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: root.icon !== "" || root.drawnIcon ? root.iconSpacing : 0

        Loader {
            active: root.drawnIcon !== null
            visible: active
            anchors.verticalCenter: parent.verticalCenter
            sourceComponent: root.drawnIcon
        }

        Text {
            visible: root.icon !== ""
            width: visible ? root.iconSize : 0
            height: root.iconSize
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.icon
            color: root.iconColor
            font.family: "FiraCode Nerd Font"
            font.pixelSize: root.iconSize
            font.weight: Font.Medium
        }

        Text {
            visible: root.text !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            color: root.foreground
            font.family: "Inter"
            font.pixelSize: 17
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
    }

    HoverHandler {
        id: hover
        cursorShape: root.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
    }

    // Reading an item is hover-only; clicking is reserved for items that
    // actually do something (cycle the power profile, mute, open a menu).
    TapHandler {
        id: primaryTap
        enabled: root.clickable
        acceptedButtons: Qt.LeftButton
        onTapped: root.clicked()
    }

    // Right-click is the escape hatch for an item whose left-click had to be
    // handed over to a dropdown: audio keeps one-click mute here.
    TapHandler {
        enabled: root.secondaryClickable
        acceptedButtons: Qt.RightButton
        onTapped: root.secondaryClicked()
    }

    BarTooltip {
        anchorItem: root
        barWindow: root.barWindow
        title: root.tooltipTitle
        body: root.tooltipBody
        active: hover.hovered && !primaryTap.pressed && !root.suppressTooltip
    }

}
