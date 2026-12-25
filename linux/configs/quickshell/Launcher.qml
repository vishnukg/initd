import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "bar-logic.mjs" as BarLogic

// Spotlight-style app launcher ($mod+d, Copilot key): centred frosted card
// matching QuickSettings, AltTab and Overview. Created through a LazyLoader
// in shell.qml so it holds zero memory while closed.
PanelWindow {
    id: launcher

    required property var shell

    property string query: ""
    property int selectedIndex: 0
    readonly property var results: BarLogic.filterApplications(DesktopEntries.applications.values, query, 50)

    onQueryChanged: {
        selectedIndex = 0;
        listView.positionViewAtBeginning();
    }

    onResultsChanged: {
        if (selectedIndex >= results.length)
            selectedIndex = Math.max(0, results.length - 1);
    }

    function close() {
        shell.launcherOpen = false;
    }

    function moveSelection(delta) {
        if (results.length === 0)
            return;
        selectedIndex = (selectedIndex + delta + results.length) % results.length;
        listView.positionViewAtIndex(selectedIndex, ListView.Contain);
    }

    function launchIndex(index) {
        const entry = results[index];
        if (!entry)
            return;
        close();
        entry.execute();
    }

    function subtitleFor(entry) {
        if (!entry)
            return "";
        const generic = (entry.genericName || "").trim();
        if (generic && generic.toLowerCase() !== (entry.name || "").trim().toLowerCase())
            return generic;
        return (entry.comment || "").trim();
    }

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.namespace: "quickshell-launcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    HyprlandFocusGrab {
        windows: [launcher]
        active: true
        onCleared: launcher.close()
    }

    Component.onCompleted: {
        Qt.callLater(function () {
            searchInput.forceActiveFocus();
        });
        enterAnim.start();
    }

    // Backdrop click dismisses the launcher.
    MouseArea {
        id: backdrop
        anchors.fill: parent
        onClicked: launcher.close()
    }

    GlassSurface {
        id: card

        property real dragOffsetX: 0
        property real dragOffsetY: 0
        property real animOffset: -10

        x: Math.max(16, Math.min(parent.width - width - 16, Math.round((parent.width - width) / 2 + dragOffsetX)))
        y: Math.max(16, Math.min(parent.height - height - 16, Math.round(parent.height * 0.18 + dragOffsetY + animOffset)))
        opacity: 0
        scale: 0.96
        transformOrigin: Item.Top

        width: Math.min(620, parent.width - 48)
        height: contentCol.implicitHeight
        radius: 22

        ParallelAnimation {
            id: enterAnim
            NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: 120; easing.type: Easing.OutCubic }
            NumberAnimation { target: card; property: "scale"; from: 0.96; to: 1.0; duration: 155; easing.type: Easing.OutCubic }
            NumberAnimation { target: card; property: "animOffset"; from: -10; to: 0; duration: 155; easing.type: Easing.OutCubic }
        }

        // Absorb clicks inside the card so they do not reach the backdrop,
        // and let dragging anywhere on the card frame move it like Spotlight.
        MouseArea {
            anchors.fill: parent
            property real pressGlobalX: 0
            property real pressGlobalY: 0
            property real startOffsetX: 0
            property real startOffsetY: 0

            onPressed: function (mouse) {
                const pt = mapToItem(backdrop, mouse.x, mouse.y);
                pressGlobalX = pt.x;
                pressGlobalY = pt.y;
                startOffsetX = card.dragOffsetX;
                startOffsetY = card.dragOffsetY;
                searchInput.forceActiveFocus();
            }

            onPositionChanged: function (mouse) {
                if (!pressed)
                    return;
                const pt = mapToItem(backdrop, mouse.x, mouse.y);
                card.dragOffsetX = startOffsetX + (pt.x - pressGlobalX);
                card.dragOffsetY = startOffsetY + (pt.y - pressGlobalY);
            }
        }

        Column {
            id: contentCol
            width: parent.width

            // --- Search header (also a drag handle) ---
            Item {
                width: parent.width
                height: 60

                MouseArea {
                    anchors.fill: parent
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property real pressGlobalX: 0
                    property real pressGlobalY: 0
                    property real startOffsetX: 0
                    property real startOffsetY: 0

                    onPressed: function (mouse) {
                        const pt = mapToItem(backdrop, mouse.x, mouse.y);
                        pressGlobalX = pt.x;
                        pressGlobalY = pt.y;
                        startOffsetX = card.dragOffsetX;
                        startOffsetY = card.dragOffsetY;
                        searchInput.forceActiveFocus();
                    }

                    onPositionChanged: function (mouse) {
                        if (!pressed)
                            return;
                        const pt = mapToItem(backdrop, mouse.x, mouse.y);
                        card.dragOffsetX = startOffsetX + (pt.x - pressGlobalX);
                        card.dragOffsetY = startOffsetY + (pt.y - pressGlobalY);
                    }
                }

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 18
                        rightMargin: 16
                    }
                    spacing: 12

                    Text {
                        text: "\u{f0349}"
                        color: Theme.accent
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 21
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Search apps…"
                            color: Theme.textDim
                            font.family: "Inter"
                            font.pixelSize: 18
                            font.weight: Font.Normal
                            visible: searchInput.text === ""
                        }

                        TextInput {
                            id: searchInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text
                            selectionColor: "#448cc8f2"
                            selectedTextColor: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 18
                            font.weight: Font.Medium
                            clip: true
                            focus: true

                            onTextChanged: launcher.query = text

                            Keys.onEscapePressed: function (event) {
                                launcher.close();
                                event.accepted = true;
                            }
                            Keys.onDownPressed: function (event) {
                                launcher.moveSelection(1);
                                event.accepted = true;
                            }
                            Keys.onUpPressed: function (event) {
                                launcher.moveSelection(-1);
                                event.accepted = true;
                            }
                            Keys.onReturnPressed: function (event) {
                                launcher.launchIndex(launcher.selectedIndex);
                                event.accepted = true;
                            }
                            Keys.onEnterPressed: function (event) {
                                launcher.launchIndex(launcher.selectedIndex);
                                event.accepted = true;
                            }
                            Keys.onTabPressed: function (event) {
                                launcher.moveSelection(1);
                                event.accepted = true;
                            }
                            Keys.onBacktabPressed: function (event) {
                                launcher.moveSelection(-1);
                                event.accepted = true;
                            }
                            Keys.onPressed: function (event) {
                                if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_N || event.key === Qt.Key_J)) {
                                    launcher.moveSelection(1);
                                    event.accepted = true;
                                } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_P || event.key === Qt.Key_K)) {
                                    launcher.moveSelection(-1);
                                    event.accepted = true;
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: launcher.results.length > 0
                        implicitWidth: countLabel.implicitWidth + 14
                        implicitHeight: 24
                        radius: 12
                        color: "#1e8cc8f2"

                        Text {
                            id: countLabel
                            anchors.centerIn: parent
                            text: String(launcher.results.length)
                            color: Theme.accent
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: "#1affffff"
            }

            // --- Empty state ---
            Item {
                visible: launcher.results.length === 0
                width: parent.width
                height: visible ? 84 : 0

                Text {
                    anchors.centerIn: parent
                    text: "No matching applications"
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: Font.Medium
                }
            }

            // --- Results list ---
            Item {
                visible: launcher.results.length > 0
                width: parent.width
                height: visible ? Math.min(launcher.results.length * 54 + 16, 420) : 0

                ListView {
                    id: listView
                    anchors {
                        fill: parent
                        topMargin: 8
                        bottomMargin: 8
                        leftMargin: 8
                        rightMargin: 8
                    }
                    model: launcher.results
                    clip: true
                    spacing: 2
                    boundsBehavior: Flickable.StopAtBounds
                    highlightMoveDuration: 110

                    delegate: Rectangle {
                        id: row

                        required property var modelData
                        required property int index
                        readonly property bool selected: index === launcher.selectedIndex
                        readonly property string subtitle: launcher.subtitleFor(modelData)

                        width: listView.width
                        height: 52
                        radius: 13
                        color: selected ? "#2a8cc8f2" : (rowArea.containsMouse ? Theme.glassCardHover : "transparent")
                        border.width: selected ? 1 : 0
                        border.color: "#66a8d8f8"

                        Behavior on color { ColorAnimation { duration: 100; easing.type: Easing.OutCubic } }

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 12
                                rightMargin: 14
                            }
                            spacing: 13

                            Item {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34

                                Image {
                                    id: appIcon
                                    anchors.fill: parent
                                    source: row.modelData && row.modelData.icon
                                        ? Quickshell.iconPath(row.modelData.icon, true) : ""
                                    sourceSize.width: 68
                                    sourceSize.height: 68
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                    asynchronous: true
                                    visible: status === Image.Ready
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 9
                                    color: "#16ffffff"
                                    visible: appIcon.status !== Image.Ready

                                    Text {
                                        anchors.centerIn: parent
                                        text: row.modelData && row.modelData.name
                                            ? row.modelData.name.charAt(0).toUpperCase() : "?"
                                        color: Theme.textMuted
                                        font.family: "Inter"
                                        font.pixelSize: 15
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: row.modelData ? row.modelData.name : ""
                                    color: row.selected ? Theme.text : "#d8dce6"
                                    elide: Text.ElideRight
                                    font.family: "Inter"
                                    font.pixelSize: 15
                                    font.weight: row.selected ? Font.DemiBold : Font.Medium
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: row.subtitle !== ""
                                    text: row.subtitle
                                    color: Theme.textDim
                                    elide: Text.ElideRight
                                    font.family: "Inter"
                                    font.pixelSize: 12
                                }
                            }

                            Text {
                                visible: row.selected
                                text: "↵"
                                color: Theme.accent
                                font.family: "Inter"
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }
                        }

                        // MouseArea rather than TapHandler: on WlrLayer.Overlay
                        // TapHandler never fires clicks in Quickshell 0.2.1.
                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            property real lastX: -1
                            property real lastY: -1
                            onPositionChanged: function (mouse) {
                                if (lastX < 0) {
                                    lastX = mouse.x;
                                    lastY = mouse.y;
                                    return;
                                }
                                if (Math.abs(mouse.x - lastX) > 2 || Math.abs(mouse.y - lastY) > 2) {
                                    lastX = mouse.x;
                                    lastY = mouse.y;
                                    if (launcher.selectedIndex !== row.index)
                                        launcher.selectedIndex = row.index;
                                }
                            }
                            onExited: {
                                lastX = -1;
                                lastY = -1;
                            }
                            onClicked: launcher.launchIndex(row.index)
                        }
                    }
                }
            }
        }
    }
}
