import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "bar-logic.mjs" as BarLogic

// Docker dropdown anchored to the bar's Docker item: lists running containers
// with per-container actions (logs, shell, restart, stop) and a two-step
// "Stop all" action. Respects Docker's socket activation: opening the menu
// while the daemon is asleep never wakes dockerd unless the user clicks
// "Wake daemon". Container stop/restart runs on shell.qml so closing the menu
// mid-stop never kills the in-flight Docker command.
BarMenu {
    id: root

    required property var shell

    readonly property bool daemonAsleep: root.shell.dockerText === "–"
    readonly property string busyId: root.shell.dockerBusyId
    readonly property string busyLabel: root.shell.dockerBusyLabel
    readonly property bool stoppingAll: root.shell.dockerStoppingAll
    readonly property bool actionRunning: root.shell.dockerActionRunning
    property var containers: []
    property bool loading: false
    property string errorText: ""
    property bool armedStopAll: false

    readonly property string shownError: root.errorText !== "" ? root.errorText : root.shell.dockerActionError

    menuWidth: 416
    maxHeight: 560
    contentHeight: contentCol.implicitHeight

    Component.onCompleted: {
        if (!root.daemonAsleep)
            root.refresh();
    }

    Connections {
        target: root.shell
        function onDockerActionFinished() {
            if (!root.daemonAsleep)
                root.refresh();
        }
    }

    function refresh() {
        if (listProcess.running)
            return;
        root.loading = true;
        root.errorText = "";
        listProcess.running = true;
    }

    function wakeDaemon() {
        if (listProcess.running)
            return;
        root.loading = true;
        root.errorText = "";
        listProcess.running = true;
    }

    function openLogs(name) {
        Quickshell.execDetached(["kitty", "docker", "logs", "-f", "--tail", "200", name]);
        root.close();
    }

    function openShell(name) {
        Quickshell.execDetached(["kitty", "docker", "exec", "-it", name, "sh"]);
        root.close();
    }

    function runContainerAction(verb, container) {
        if (root.actionRunning || root.stoppingAll)
            return;
        root.armedStopAll = false;
        disarmTimer.stop();
        root.errorText = "";
        const notice = (verb === "restart" ? "Restarted " : "Stopped ") + container.name;
        const label = verb === "restart" ? "Restarting…" : "Stopping…";
        root.shell.runDockerAction(["docker", verb, container.id], notice, container.id, label, false);
    }

    function triggerStopAll() {
        if (root.actionRunning || root.stoppingAll || root.containers.length === 0)
            return;
        if (!root.armedStopAll) {
            root.armedStopAll = true;
            disarmTimer.restart();
            return;
        }
        root.armedStopAll = false;
        disarmTimer.stop();
        const ids = [];
        for (let i = 0; i < root.containers.length; i++)
            ids.push(root.containers[i].id);
        root.errorText = "";
        const count = ids.length;
        const notice = "Stopped " + count + " container" + (count === 1 ? "" : "s");
        root.shell.runDockerAction(["docker", "stop"].concat(ids), notice, "", "Stopping…", true);
    }

    Timer {
        id: disarmTimer
        interval: 3000
        onTriggered: root.armedStopAll = false
    }

    Process {
        id: listProcess

        property string lastError: ""

        command: ["docker", "ps", "--format", "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}"]

        stdout: StdioCollector {
            onStreamFinished: {
                root.containers = BarLogic.parseDockerContainers(text);
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                const msg = text.trim();
                if (msg)
                    listProcess.lastError = msg.split("\n")[0];
            }
        }

        onStarted: lastError = ""
        onExited: function (exitCode) {
            root.loading = false;
            if (exitCode !== 0) {
                root.containers = [];
                root.errorText = lastError || "Could not reach Docker daemon";
            }
            root.shell.refreshDocker();
        }
    }

    component IconAction: Rectangle {
        id: btn

        property string glyph: ""
        property string hint: ""
        property bool destructive: false
        property bool enabledAction: true
        readonly property bool isHovered: btnHover.hovered
        signal triggered()

        width: 28
        height: 28
        radius: 8
        color: !enabledAction
            ? "transparent"
            : btnHover.hovered
                ? (destructive ? "#2be0788a" : "#22ffffff")
                : "transparent"

        Behavior on color { ColorAnimation { duration: 100 } }

        Text {
            anchors.centerIn: parent
            text: btn.glyph
            color: !btn.enabledAction
                ? Theme.textDisabled
                : btn.destructive
                    ? (btnHover.hovered ? Theme.bad : Theme.textMuted)
                    : (btnHover.hovered ? Theme.text : Theme.textMuted)
            font.family: "FiraCode Nerd Font"
            font.pixelSize: 15
        }

        HoverHandler {
            id: btnHover
            enabled: btn.enabledAction
            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            enabled: btn.enabledAction
            onTapped: btn.triggered()
        }
    }

    Column {
        id: contentCol

        width: parent.width
        spacing: 10

        // --- Header ---
        RowLayout {
            width: parent.width
            spacing: 8

            Text {
                text: "\u{f0868}"
                color: root.containers.length > 0 ? Theme.text : Theme.textMuted
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 22
            }

            Text {
                text: "Docker"
                color: Theme.text
                font.family: "Inter"
                font.pixelSize: 16
                font.weight: Font.DemiBold
            }

            // Live status pill
            Rectangle {
                implicitWidth: badgeRow.implicitWidth + 16
                implicitHeight: 24
                radius: 12
                color: root.containers.length > 0 ? "#208fd6b8" : "#12ffffff"

                Row {
                    id: badgeRow
                    anchors.centerIn: parent
                    spacing: 6

                    Rectangle {
                        visible: root.containers.length > 0
                        width: 6
                        height: 6
                        radius: 3
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.good
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.loading
                            ? "Refreshing…"
                            : root.daemonAsleep
                                ? "Asleep"
                                : root.containers.length > 0
                                    ? root.containers.length + " running"
                                    : "Idle"
                        color: root.containers.length > 0 ? Theme.good : Theme.textMuted
                        font.family: "Inter"
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                }
            }

            Item { Layout.fillWidth: true }

            IconAction {
                visible: !root.daemonAsleep
                glyph: "\u{f0450}"
                enabledAction: !root.loading && !root.stoppingAll
                onTriggered: root.refresh()
            }
        }

        // Error banner (only when something failed)
        Rectangle {
            visible: root.shownError !== ""
            width: parent.width
            implicitHeight: visible ? errorLabel.implicitHeight + 14 : 0
            radius: 10
            color: "#20e0788a"
            border.width: 1
            border.color: "#40e0788a"

            Text {
                id: errorLabel
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: 10
                    rightMargin: 10
                }
                text: root.shownError
                color: Theme.bad
                wrapMode: Text.WordWrap
                font.family: "Inter"
                font.pixelSize: 12
            }
        }

        // --- Asleep state (does not wake socket-activated dockerd) ---
        Column {
            visible: root.daemonAsleep && !root.loading && root.containers.length === 0
            width: parent.width
            topPadding: 14
            bottomPadding: 14
            spacing: 6

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "\u{f0868}"
                color: Theme.textDisabled
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 30
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Docker daemon is asleep"
                color: Theme.textMuted
                font.family: "Inter"
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Socket-activated — starts on first command"
                color: Theme.textDim
                font.family: "Inter"
                font.pixelSize: 12
            }

            Item { width: 1; height: 6 }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: wakeText.implicitWidth + 24
                height: 30
                radius: 9
                color: wakeHover.hovered ? "#24ffffff" : "#14ffffff"
                border.width: 1
                border.color: "#1effffff"

                Behavior on color { ColorAnimation { duration: 100 } }

                Text {
                    id: wakeText
                    anchors.centerIn: parent
                    text: "Wake daemon"
                    color: Theme.text
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                HoverHandler { id: wakeHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: root.wakeDaemon() }
            }
        }

        // --- Empty state (daemon awake, 0 containers) ---
        Column {
            visible: !root.daemonAsleep && !root.loading && root.containers.length === 0 && root.shownError === ""
            width: parent.width
            topPadding: 16
            bottomPadding: 16
            spacing: 5

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "\u{f0868}"
                color: Theme.textDisabled
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 28
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "No running containers"
                color: Theme.textMuted
                font.family: "Inter"
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Running containers will appear here"
                color: Theme.textDim
                font.family: "Inter"
                font.pixelSize: 12
            }
        }

        // --- Running containers ---
        Flickable {
            visible: root.containers.length > 0
            width: parent.width
            height: visible ? Math.min(listCol.implicitHeight, 336) : 0
            contentHeight: listCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: listCol
                width: parent.width
                spacing: 6

                Repeater {
                    model: root.containers

                    delegate: Rectangle {
                        id: card

                        required property var modelData
                        readonly property bool isBusy: root.stoppingAll || root.busyId === modelData.id

                        width: listCol.width
                        height: 60
                        radius: 13
                        color: cardHover.hovered ? Theme.glassCardHover : Theme.glassCard
                        border.width: 1
                        border.color: cardHover.hovered ? Theme.glassBorder : Theme.glassInnerRim

                        Behavior on color { ColorAnimation { duration: 115; easing.type: Easing.OutCubic } }

                        HoverHandler { id: cardHover }

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 11
                                rightMargin: 8
                            }
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 7
                                Layout.preferredHeight: 7
                                radius: 3.5
                                color: card.isBusy ? Theme.warn : Theme.good
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: card.modelData.name
                                    color: Theme.text
                                    elide: Text.ElideRight
                                    font.family: "Inter"
                                    font.pixelSize: 15
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: card.isBusy
                                        ? (root.stoppingAll ? "Stopping…" : root.busyLabel)
                                        : logsBtn.isHovered ? logsBtn.hint
                                        : shellBtn.isHovered ? shellBtn.hint
                                        : restartBtn.isHovered ? restartBtn.hint
                                        : stopBtn.isHovered ? stopBtn.hint
                                        : (card.modelData.shortImage
                                            ? card.modelData.shortImage + (card.modelData.compactStatus ? "  \u00b7  " + card.modelData.compactStatus : "")
                                            : card.modelData.compactStatus)
                                    color: card.isBusy
                                        ? Theme.warn
                                        : stopBtn.isHovered
                                            ? Theme.bad
                                            : (logsBtn.isHovered || shellBtn.isHovered || restartBtn.isHovered)
                                                ? Theme.text
                                                : Theme.textDim
                                    elide: Text.ElideRight
                                    font.family: "Inter"
                                    font.pixelSize: 13
                                }
                            }

                            Row {
                                spacing: 2

                                IconAction {
                                    id: logsBtn
                                    glyph: "\u{f0219}"
                                    hint: "Open live logs"
                                    enabledAction: !card.isBusy && !root.stoppingAll
                                    onTriggered: root.openLogs(card.modelData.name)
                                }

                                IconAction {
                                    id: shellBtn
                                    glyph: "\u{f018d}"
                                    hint: "Open container shell"
                                    enabledAction: !card.isBusy && !root.stoppingAll
                                    onTriggered: root.openShell(card.modelData.name)
                                }

                                IconAction {
                                    id: restartBtn
                                    glyph: "\u{f0709}"
                                    hint: "Restart container"
                                    enabledAction: !card.isBusy && !root.stoppingAll && !root.actionRunning
                                    onTriggered: root.runContainerAction("restart", card.modelData)
                                }

                                IconAction {
                                    id: stopBtn
                                    glyph: "\u{f04db}"
                                    hint: "Stop container"
                                    destructive: true
                                    enabledAction: !card.isBusy && !root.stoppingAll && !root.actionRunning
                                    onTriggered: root.runContainerAction("stop", card.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }

        // --- Footer: Stop all running containers ---
        Rectangle {
            visible: root.containers.length > 0
            width: parent.width
            height: 1
            color: "#18ffffff"
        }

        Rectangle {
            visible: root.containers.length > 0
            width: parent.width
            height: visible ? 42 : 0
            radius: 10
            color: root.stoppingAll
                ? "#18e8b87a"
                : root.armedStopAll
                    ? Theme.bad
                    : stopAllHover.hovered ? "#2ae0788a" : "#18e0788a"
            border.width: 1
            border.color: root.stoppingAll
                ? "#40e8b87a"
                : root.armedStopAll ? Theme.bad : "#35e0788a"

            Behavior on color { ColorAnimation { duration: 120 } }

            Row {
                anchors.centerIn: parent
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u{f04db}"
                    color: root.stoppingAll
                        ? Theme.warn
                        : root.armedStopAll ? Theme.onAccent : Theme.bad
                    font.family: "FiraCode Nerd Font"
                    font.pixelSize: 16
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.stoppingAll
                        ? "Stopping " + root.containers.length + " container" + (root.containers.length === 1 ? "" : "s") + "…"
                        : root.armedStopAll
                            ? "Click again to stop all " + root.containers.length + " container" + (root.containers.length === 1 ? "" : "s")
                            : root.containers.length === 1
                                ? "Stop running container"
                                : "Stop all " + root.containers.length + " containers"
                    color: root.stoppingAll
                        ? Theme.warn
                        : root.armedStopAll ? Theme.onAccent : Theme.bad
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }
            }

            HoverHandler {
                id: stopAllHover
                enabled: !root.stoppingAll && !root.actionRunning
                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                enabled: !root.stoppingAll && !root.actionRunning
                onTapped: root.triggerStopAll()
            }
        }
    }
}
