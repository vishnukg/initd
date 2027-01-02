import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "bar-logic.mjs" as BarLogic

// Unified Date & Notification Center opened by clicking the clock (or calling
// `qs ipc --any-display call bar toggleCalendar`). Two-column Liquid Glass
// sheet anchored top-right (matching QuickSettings): Notifications on the left
// and an interactive Month Calendar on the right, keeping height stable even
// as notifications arrive or are cleared.
//
// Runs on WlrLayer.Overlay, so every clickable control uses MouseArea rather
// than TapHandler.
PanelWindow {
    id: sheet

    required property var shell
    required property var center
    signal dismissed()

    property date today: new Date()
    property int shownMonth: today.getMonth()
    property int shownYear: today.getFullYear()
    property bool isClosing: false
    readonly property bool viewingToday: sheet.shownMonth === sheet.today.getMonth()
        && sheet.shownYear === sheet.today.getFullYear()

    function close() {
        if (isClosing)
            return;
        isClosing = true;
        dismissed();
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

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    implicitWidth: 688
    implicitHeight: calendarCol.implicitHeight + 28

    anchors {
        top: true
        right: true
    }

    margins {
        top: 52
        right: 10
    }

    WlrLayershell.namespace: "quickshell-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    HyprlandFocusGrab {
        windows: [sheet]
        active: true
        onCleared: sheet.close()
    }

    component NavButton: Rectangle {
        id: nav

        property string glyph: ""
        signal triggered()

        implicitWidth: 28
        implicitHeight: 28
        radius: 14
        color: navHover.hovered ? "#22ffffff" : "#0effffff"
        border.width: 1
        border.color: navHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

        Behavior on color { ColorAnimation { duration: 100 } }

        Text {
            anchors.centerIn: parent
            text: nav.glyph
            color: navHover.hovered ? Theme.text : Theme.textMuted
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 16
        }

        HoverHandler { id: navHover; cursorShape: Qt.PointingHandCursor }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: nav.triggered()
        }
    }

    GlassSurface {
        id: cardRoot

        anchors.fill: parent
        radius: 22
        transformOrigin: Item.TopRight

        Component.onCompleted: enterAnim.restart()

        ParallelAnimation {
            id: enterAnim
            NumberAnimation { target: cardRoot; property: "opacity"; from: 0; to: 1; duration: 130; easing.type: Easing.OutCubic }
            NumberAnimation { target: cardRoot; property: "scale"; from: 0.97; to: 1.0; duration: 155; easing.type: Easing.OutCubic }
        }

        focus: true
        Keys.onEscapePressed: sheet.close()

        RowLayout {
            id: splitRow

            anchors {
                fill: parent
                margins: 14
            }
            spacing: 14

            // =================================================================
            // LEFT PANE: NOTIFICATION CENTER
            // =================================================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Notifications"
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        visible: sheet.center.history.length > 0
                        implicitWidth: notifCount.implicitWidth + 12
                        implicitHeight: 20
                        radius: 10
                        color: "#228cc8f2"
                        border.width: 1
                        border.color: "#448cc8f2"

                        Text {
                            id: notifCount
                            anchors.centerIn: parent
                            text: String(sheet.center.history.length)
                            color: Theme.accent
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Quick Do Not Disturb pill toggle
                    Rectangle {
                        implicitWidth: dndRow.implicitWidth + 14
                        implicitHeight: 26
                        radius: 13
                        color: sheet.center.doNotDisturb
                            ? (dndHover.hovered ? "#308cc8f2" : "#228cc8f2")
                            : (dndHover.hovered ? "#1effffff" : "#0effffff")
                        border.width: 1
                        border.color: sheet.center.doNotDisturb ? "#508cc8f2" : Theme.glassInnerRim

                        Behavior on color { ColorAnimation { duration: 100 } }

                        Row {
                            id: dndRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: sheet.center.doNotDisturb ? "\u{f009b}" : "\u{f009a}"
                                color: sheet.center.doNotDisturb ? Theme.accent : Theme.textMuted
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 13
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: sheet.center.doNotDisturb ? "Silenced" : "DND"
                                color: sheet.center.doNotDisturb ? Theme.accent : Theme.textMuted
                                font.family: "Inter"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }

                        HoverHandler { id: dndHover; cursorShape: Qt.PointingHandCursor }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.center.doNotDisturb = !sheet.center.doNotDisturb
                        }
                    }

                    Rectangle {
                        visible: sheet.center.history.length > 0
                        implicitWidth: clearLabel.implicitWidth + 16
                        implicitHeight: 26
                        radius: 13
                        color: clearHover.hovered ? "#22ffffff" : "#0effffff"
                        border.width: 1
                        border.color: clearHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            id: clearLabel
                            anchors.centerIn: parent
                            text: "Clear"
                            color: clearHover.hovered ? Theme.text : Theme.textMuted
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.center.clearAll()
                        }
                    }
                }

                // Empty state
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: sheet.center.history.length === 0

                    Column {
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 44
                            height: 44
                            radius: 22
                            color: "#10ffffff"
                            border.width: 1
                            border.color: Theme.glassInnerRim

                            Text {
                                anchors.centerIn: parent
                                text: sheet.center.doNotDisturb ? "\u{f009b}" : "\u{f009a}"
                                color: sheet.center.doNotDisturb ? Theme.accent : Theme.textDim
                                font.family: "FiraCode Nerd Font"
                                font.pixelSize: 20
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "You're all caught up"
                            color: Theme.textMuted
                            font.family: "Inter"
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: sheet.center.doNotDisturb
                                ? "Do Not Disturb is active"
                                : "New notifications will appear here"
                            color: Theme.textDim
                            font.family: "Inter"
                            font.pixelSize: 12
                        }
                    }
                }

                // Notification history list
                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: sheet.center.history.length > 0
                    contentHeight: notifList.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: notifList
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: ScriptModel {
                                values: sheet.center.history
                            }

                            delegate: NotificationCard {
                                required property var modelData
                                notification: modelData
                                width: notifList.width
                                compact: true
                                elevated: false
                                radius: 14
                            }
                        }
                    }
                }
            }

            // Vertical hairline separator between panes
            Rectangle {
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                color: "#16ffffff"
            }

            // =================================================================
            // RIGHT PANE: CALENDAR
            // =================================================================
            ColumnLayout {
                id: calendarCol

                Layout.preferredWidth: 312
                Layout.alignment: Qt.AlignTop
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "\u{f00ed}"
                        color: Theme.accent
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 20
                    }

                    Text {
                        text: Qt.formatDate(new Date(sheet.shownYear, sheet.shownMonth, 1), "MMMM yyyy")
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        visible: !sheet.viewingToday
                        implicitWidth: todayPillLabel.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: todayPillHover.hovered ? "#308cc8f2" : "#228cc8f2"
                        border.width: 1
                        border.color: "#508cc8f2"

                        Behavior on color { ColorAnimation { duration: 85 } }

                        Text {
                            id: todayPillLabel
                            anchors.centerIn: parent
                            text: "Today"
                            color: Theme.accent
                            font.family: "Inter"
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        HoverHandler { id: todayPillHover; cursorShape: Qt.PointingHandCursor }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: sheet.jumpToday()
                        }
                    }

                    Item { Layout.fillWidth: true }

                    NavButton {
                        glyph: "\u{f0141}"
                        onTriggered: sheet.moveMonth(-1)
                    }

                    NavButton {
                        glyph: "\u{f0142}"
                        onTriggered: sheet.moveMonth(1)
                    }
                }

                // Calendar grid card
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: gridCol.implicitHeight + 16
                    radius: 16
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassInnerRim

                    Column {
                        id: gridCol

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 8
                        }
                        spacing: 5

                        Grid {
                            anchors.horizontalCenter: parent.horizontalCenter
                            columns: 7
                            rowSpacing: 4
                            columnSpacing: 4

                            Repeater {
                                model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

                                delegate: Text {
                                    required property string modelData
                                    width: 38
                                    height: 22
                                    text: modelData
                                    color: Theme.textDim
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    font.family: "Inter"
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }

                            Repeater {
                                model: 42

                                delegate: Rectangle {
                                    required property int index
                                    readonly property date cellDate: sheet.cellDate(index)
                                    readonly property bool currentMonth: cellDate.getMonth() === sheet.shownMonth
                                        && cellDate.getFullYear() === sheet.shownYear
                                    readonly property bool todayCell: sheet.isToday(cellDate)

                                    width: 38
                                    height: 34
                                    radius: 10
                                    color: todayCell
                                        ? Theme.accent
                                        : cellHover.hovered ? "#16ffffff" : "transparent"

                                    Behavior on color { ColorAnimation { duration: 75 } }

                                    HoverHandler { id: cellHover }

                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.cellDate.getDate()
                                        color: parent.todayCell
                                            ? Theme.onAccent
                                            : parent.currentMonth ? Theme.text : Theme.textDisabled
                                        font.family: "Inter"
                                        font.pixelSize: 14
                                        font.weight: parent.todayCell ? Font.Bold : Font.Medium
                                        font.features: { "tnum": 1 }
                                    }
                                }
                            }
                        }
                    }
                }

                // Footer: full date + ISO week pill
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: Qt.formatDate(sheet.today, "dddd, d MMMM")
                        color: Theme.textMuted
                        font.family: "Inter"
                        font.pixelSize: 13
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
                            text: "W" + BarLogic.isoWeekNumber(sheet.today)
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
