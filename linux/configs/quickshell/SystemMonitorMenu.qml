import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "bar-logic.mjs" as BarLogic

// System Monitor dropdown anchored to the bar's CPU/RAM/Disk cluster: shows
// live CPU, Memory and Disk cards with pastel blue/mint progress bars, a graph
// of each core's last minute (kept by shell.qml from its own readings), the top
// processes sorted by CPU or RAM (queried only while open — zero polling), and
// a one-click btop launcher.
Scope {
    id: root

    required property var anchorItem
    required property var barWindow
    required property var shell

    property string sortBy: "cpu" // "cpu" | "mem"
    property var measured: []
    readonly property var processes: BarLogic.topProcesses(measured, sortBy, 6)
    property string uptimeText: ""
    property bool loading: false
    property bool opened: false

    function open() {
        uptimeFile.reload();
        root.opened = true;
        root.refresh();
    }

    function close() {
        root.opened = false;
    }

    function refresh() {
        if (topProcess.running)
            return;
        root.loading = true;
        topProcess.running = true;
    }

    function openBtop() {
        Quickshell.execDetached(["kitty", "btop"]);
        root.close();
    }

    function barColor(percentText, baseColor) {
        const value = parseInt(percentText, 10);
        if (!isNaN(value) && value >= 90)
            return Theme.bad;
        if (!isNaN(value) && value >= 70)
            return Theme.warn;
        return baseColor;
    }

    FileView {
        id: uptimeFile
        path: "/proc/uptime"
        onLoaded: root.uptimeText = BarLogic.formatUptime(text())
    }

    Process {
        id: topProcess

        // Two rounds a second apart, so CPU is what each process uses now.
        command: ["top", "-b", "-n", "2", "-d", "1", "-w", "200"]
        stdout: StdioCollector {
            onStreamFinished: root.measured = BarLogic.parseTop(text)
        }

        onExited: root.loading = false
    }

    component StatCard: Rectangle {
        id: stat

        property string glyph: ""
        property string label: ""
        property string value: "--"
        property string percent: "--%"
        property color tint: Theme.accent

        Layout.fillWidth: true
        implicitHeight: 82
        radius: 13
        color: Theme.glassCard
        border.width: 1
        border.color: Theme.glassInnerRim

        ColumnLayout {
            anchors {
                fill: parent
                margins: 10
            }
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Text {
                    text: stat.glyph
                    color: stat.tint
                    font.family: "FiraCode Nerd Font"
                    font.pixelSize: 16
                }

                Text {
                    Layout.fillWidth: true
                    text: stat.label
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Text {
                    text: stat.value
                    color: Theme.text
                    font.family: "Inter"
                    font.pixelSize: 17
                    font.weight: Font.Bold
                    font.features: { "tnum": 1 }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: stat.percent !== stat.value
                    text: stat.percent
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 4
                radius: 2
                color: "#1cffffff"

                Rectangle {
                    height: parent.height
                    radius: 2
                    width: Math.max(4, parent.width * BarLogic.fraction(stat.percent))
                    color: stat.tint
                    Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
            }
        }
    }

    component CoreGraph: Rectangle {
        id: core

        required property int index
        readonly property var entry: root.shell.coreLoads[index] || { id: index, loads: [] }
        readonly property string percent: entry.loads.length > 0
            ? entry.loads[entry.loads.length - 1] + "%" : "--%"
        readonly property color tint: root.barColor(percent, Theme.accent)

        Layout.fillWidth: true
        implicitHeight: 62
        radius: 10
        color: Theme.glassCard
        border.width: 1
        border.color: Theme.glassInnerRim

        Text {
            anchors { left: parent.left; top: parent.top; leftMargin: 7; topMargin: 5 }
            text: BarLogic.coreLabel(core.entry.id, root.shell.performanceCpus)
            color: Theme.textDim
            font.family: "Inter"
            font.pixelSize: 11
            font.weight: Font.DemiBold
        }

        Text {
            anchors { right: parent.right; top: parent.top; rightMargin: 7; topMargin: 5 }
            text: core.percent
            color: Theme.text
            font.family: "Inter"
            font.pixelSize: 11
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }

        Shape {
            id: graph

            readonly property var points: BarLogic.graphPoints(core.entry.loads,
                root.shell.coreHistoryLength, width, height).map(p => Qt.point(p.x, p.y))

            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                margins: 7
            }
            height: 30
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeWidth: -1
                fillColor: Qt.alpha(core.tint, 0.18)
                PathPolyline {
                    path: graph.points.length < 2 ? [] : [
                        Qt.point(graph.points[0].x, graph.height),
                        ...graph.points,
                        Qt.point(graph.width, graph.height),
                    ]
                }
            }

            ShapePath {
                strokeColor: core.tint
                strokeWidth: 1.5
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.RoundCap
                fillColor: "transparent"
                PathPolyline { path: graph.points }
            }
        }
    }

    LazyLoader {
        active: root.opened

        PopupWindow {
            id: popup

            visible: true
            color: "transparent"
            grabFocus: true
            implicitWidth: 416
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
                        text: "\u{f035b}"
                        color: Theme.accent
                        font.family: "FiraCode Nerd Font"
                        font.pixelSize: 21
                    }

                    Text {
                        text: "System"
                        color: Theme.text
                        font.family: "Inter"
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        visible: root.uptimeText !== ""
                        implicitWidth: upText.implicitWidth + 16
                        implicitHeight: 24
                        radius: 12
                        color: "#14ffffff"

                        Text {
                            id: upText
                            anchors.centerIn: parent
                            text: "Up " + root.uptimeText
                            color: Theme.textMuted
                            font.family: "Inter"
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        width: 28
                        height: 28
                        radius: 8
                        color: refreshHover.hovered ? "#22ffffff" : "transparent"

                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            anchors.centerIn: parent
                            text: "\u{f0450}"
                            color: root.loading ? Theme.textDisabled : (refreshHover.hovered ? Theme.text : Theme.textMuted)
                            font.family: "FiraCode Nerd Font"
                            font.pixelSize: 15
                        }

                        HoverHandler {
                            id: refreshHover
                            enabled: !root.loading
                            cursorShape: Qt.PointingHandCursor
                        }

                        TapHandler {
                            enabled: !root.loading
                            onTapped: root.refresh()
                        }
                    }
                }

                // --- Summary cards (CPU pastel blue, Memory & Disk pastel mint) ---
                RowLayout {
                    width: parent.width
                    spacing: 6

                    StatCard {
                        glyph: "\u{f035b}"
                        label: "CPU"
                        value: root.shell.cpuText
                        percent: root.shell.cpuText
                        tint: root.barColor(root.shell.cpuText, Theme.accent)
                    }

                    StatCard {
                        glyph: "\u{f061a}"
                        label: "Memory"
                        value: root.shell.memoryText
                        percent: root.shell.memoryPercent
                        tint: root.barColor(root.shell.memoryPercent, Theme.good)
                    }

                    StatCard {
                        glyph: "\u{f02ca}"
                        label: "Free"
                        value: root.shell.diskText
                        percent: root.shell.diskPercent
                        tint: root.barColor(root.shell.diskPercent, Theme.accent)
                    }
                }

                // --- Per-core load, last minute ---
                RowLayout {
                    width: parent.width

                    Text {
                        Layout.fillWidth: true
                        text: "Cores"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    Text {
                        text: (root.shell.performanceCpus.length > 0
                            ? "P performance  ·  E efficiency  ·  " : "") + "last minute"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 11
                    }
                }

                GridLayout {
                    readonly property int count: root.shell.coreLoads.length

                    width: parent.width
                    // One row up to eight cores, then two or more.
                    columns: count <= 8 ? Math.max(1, count) : 8
                    columnSpacing: 6
                    rowSpacing: 6
                    uniformCellWidths: true

                    Repeater {
                        model: parent.count
                        delegate: CoreGraph {}
                    }
                }

                // --- Top processes header + CPU/RAM sort pill ---
                RowLayout {
                    width: parent.width
                    spacing: 6

                    Text {
                        text: "Top processes"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitWidth: sortRow.implicitWidth + 4
                        implicitHeight: 26
                        radius: 13
                        color: "#0effffff"
                        border.width: 1
                        border.color: "#14ffffff"

                        Row {
                            id: sortRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { key: "cpu", label: "CPU" },
                                    { key: "mem", label: "RAM" },
                                ]

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool active: root.sortBy === modelData.key

                                    implicitWidth: segLabel.implicitWidth + 14
                                    implicitHeight: 22
                                    radius: 11
                                    color: active ? "#268cc8f2" : "transparent"

                                    Behavior on color { ColorAnimation { duration: 85 } }

                                    Text {
                                        id: segLabel
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: active ? Theme.accent : Theme.textDim
                                        font.family: "Inter"
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }

                                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: root.sortBy = modelData.key }
                                }
                            }
                        }
                    }
                }

                // --- Process rows ---
                Column {
                    width: parent.width
                    // Six rows' worth from the start: the first measurement
                    // takes a second, and the popup would grow under the pointer.
                    height: 6 * 36 + 5 * 5
                    spacing: 5

                    Repeater {
                        model: root.processes

                        delegate: Rectangle {
                            required property var modelData

                            width: contentCol.width
                            height: 36
                            radius: 10
                            color: Theme.glassCard
                            border.width: 1
                            border.color: Theme.glassInnerRim

                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    color: Theme.text
                                    elide: Text.ElideRight
                                    font.family: "Inter"
                                    font.pixelSize: 14
                                    font.weight: Font.Medium
                                }

                                Text {
                                    Layout.preferredWidth: 52
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.cpu.toFixed(1) + "%"
                                    color: root.sortBy === "cpu" ? Theme.accent : Theme.textDim
                                    font.family: "Inter"
                                    font.pixelSize: 13
                                    font.weight: root.sortBy === "cpu" ? Font.DemiBold : Font.Medium
                                    font.features: { "tnum": 1 }
                                }

                                Text {
                                    Layout.preferredWidth: 52
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.mem.toFixed(1) + "%"
                                    color: root.sortBy === "mem" ? Theme.good : Theme.textDim
                                    font.family: "Inter"
                                    font.pixelSize: 13
                                    font.weight: root.sortBy === "mem" ? Font.DemiBold : Font.Medium
                                    font.features: { "tnum": 1 }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: "#16ffffff"
                }

                // --- Footer: Open btop ---
                Rectangle {
                    width: parent.width
                    height: 38
                    radius: 10
                    color: btopHover.hovered ? "#22ffffff" : "#10ffffff"
                    border.width: 1
                    border.color: btopHover.hovered ? "#2cffffff" : "#16ffffff"

                    Behavior on color { ColorAnimation { duration: 100 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\u{f018d}"
                            color: Theme.text
                            font.family: "FiraCode Nerd Font"
                            font.pixelSize: 17
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Open btop"
                            color: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                    }

                    HoverHandler { id: btopHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.openBtop() }
                }
            }
        }
        }
    }
}
