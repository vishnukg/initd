import QtQuick
import QtQuick.Layouts
import Quickshell
import "bar-logic.mjs" as BarLogic

// Calendar dropdown anchored to the bar's clock item, styled to match
// DockerMenu.qml and AudioMenu.qml.
Scope {
    id: root

    required property var anchorItem
    required property var barWindow
    property date today: new Date()
    property int shownMonth: today.getMonth()
    property int shownYear: today.getFullYear()
    property bool opened: false
    readonly property bool viewingToday: root.shownMonth === root.today.getMonth()
        && root.shownYear === root.today.getFullYear()

    function open() {
        today = new Date();
        shownMonth = today.getMonth();
        shownYear = today.getFullYear();
        root.opened = true;
    }

    function close() {
        root.opened = false;
    }

    function jumpToday() {
        today = new Date();
        shownMonth = today.getMonth();
        shownYear = today.getFullYear();
    }

    function moveMonth(offset) {
        const date = new Date(shownYear, shownMonth + offset, 1);
        shownMonth = date.getMonth();
        shownYear = date.getFullYear();
    }

    function cellDate(index) {
        const firstDay = new Date(shownYear, shownMonth, 1).getDay();
        const mondayOffset = firstDay === 0 ? 6 : firstDay - 1;
        return new Date(shownYear, shownMonth, index - mondayOffset + 1);
    }

    function isToday(date) {
        return date.getFullYear() === today.getFullYear()
            && date.getMonth() === today.getMonth()
            && date.getDate() === today.getDate();
    }

    component NavButton: Rectangle {
        id: nav

        property string glyph: ""
        signal triggered()

        width: 28
        height: 28
        radius: 8
        color: navHover.hovered ? "#20ffffff" : "#0bffffff"
        border.width: 1
        border.color: navHover.hovered ? "#24ffffff" : "#10ffffff"

        Behavior on color {
            ColorAnimation { duration: 100 }
        }

        Text {
            anchors.centerIn: parent
            text: nav.glyph
            color: navHover.hovered ? Theme.text : Theme.textMuted
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 16
        }

        HoverHandler {
            id: navHover
            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: nav.triggered()
        }
    }

    LazyLoader {
        active: root.opened

        PopupWindow {
            id: popup

            visible: true
            color: "transparent"
            grabFocus: true
            implicitWidth: 368
            implicitHeight: contentCol.implicitHeight + 24

            Component.onCompleted: enterAnim.restart()

            onVisibleChanged: {
                if (!visible)
                    root.opened = false;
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
            NumberAnimation { target: cardRoot; property: "opacity"; from: 0; to: 1; duration: 115; easing.type: Easing.OutCubic }
            NumberAnimation { target: cardRoot; property: "scale"; from: 0.97; to: 1.0; duration: 145; easing.type: Easing.OutCubic }
            NumberAnimation { target: cardRoot; property: "y"; from: -5; to: 0; duration: 145; easing.type: Easing.OutCubic }
        }

        GlassSurface {
            id: cardRoot
            width: parent.width
            height: parent.height
            radius: 18
            transformOrigin: Item.Top

            focus: true
            Keys.onEscapePressed: root.close()

            Column {
                id: contentCol

                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 12
                }
                spacing: 10

                // --- Header ---
                RowLayout {
                    width: parent.width
                    spacing: 8

                    Text {
                        text: "\u{f00ed}"
                        color: Theme.accent
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 21
                    }

                    Text {
                        text: Qt.formatDate(new Date(root.shownYear, root.shownMonth, 1), "MMMM yyyy")
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    // Jump-back-to-today pill when browsing another month
                    Rectangle {
                        visible: !root.viewingToday
                        implicitWidth: todayPillLabel.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: todayPillHover.hovered ? "#308cc8f2" : "#228cc8f2"
                        border.width: 1
                        border.color: "#508cc8f2"

                        Behavior on color {
                            ColorAnimation { duration: 85 }
                        }

                        Text {
                            id: todayPillLabel
                            anchors.centerIn: parent
                            text: "Today"
                            color: Theme.accent
                            font.family: "Inter"
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        HoverHandler {
                            id: todayPillHover
                            cursorShape: Qt.PointingHandCursor
                        }

                        TapHandler {
                            onTapped: root.jumpToday()
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                    }

                    NavButton {
                        glyph: "\u{f0141}"
                        onTriggered: root.moveMonth(-1)
                    }

                    NavButton {
                        glyph: "\u{f0142}"
                        onTriggered: root.moveMonth(1)
                    }
                }

                // --- Calendar grid card ---
                Rectangle {
                    width: parent.width
                    height: gridCol.implicitHeight + 18
                    radius: 14
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    Column {
                        id: gridCol

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 9
                        }
                        spacing: 6

                        Grid {
                            anchors.horizontalCenter: parent.horizontalCenter
                            columns: 7
                            rowSpacing: 4
                            columnSpacing: 4

                            Repeater {
                                model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

                                delegate: Text {
                                    required property string modelData
                                    width: 42
                                    height: 24
                                    text: modelData
                                    color: Theme.textDim
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                            }

                            Repeater {
                                model: 42

                                delegate: Rectangle {
                                    required property int index
                                    property date cellDate: root.cellDate(index)
                                    property bool currentMonth: cellDate.getMonth() === root.shownMonth
                                        && cellDate.getFullYear() === root.shownYear
                                    property bool todayCell: root.isToday(cellDate)

                                    width: 42
                                    height: 36
                                    radius: 9
                                    color: todayCell
                                        ? Theme.accent
                                        : cellHover.hovered ? "#16ffffff" : "transparent"

                                    Behavior on color {
                                        ColorAnimation { duration: 75 }
                                    }

                                    HoverHandler {
                                        id: cellHover
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.cellDate.getDate()
                                        color: parent.todayCell
                                            ? Theme.onAccent
                                            : parent.currentMonth ? Theme.text : Theme.textDisabled
                                        font.family: "Inter"
                                        font.pixelSize: 15
                                        font.weight: parent.todayCell ? Font.Bold : Font.Medium
                                        font.features: { "tnum": 1 }
                                    }
                                }
                            }
                        }
                    }
                }

                // --- Footer: full date + ISO week pill ---
                RowLayout {
                    width: parent.width
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: Qt.formatDate(root.today, "dddd, d MMMM")
                        color: Theme.textMuted
                        font.family: "Inter"
                        font.pixelSize: 14
                        font.weight: Font.Medium
                    }

                    Rectangle {
                        implicitWidth: weekLabel.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: "#1e8fd6b8"

                        Text {
                            id: weekLabel
                            anchors.centerIn: parent
                            text: "W" + BarLogic.isoWeekNumber(root.today)
                            color: Theme.good
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }
        }
        }
    }
}
