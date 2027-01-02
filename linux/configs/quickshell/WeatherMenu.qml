import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "bar-logic.mjs" as BarLogic

// Weather dropdown anchored to the bar's weather item: hero current conditions
// card plus wind, humidity, precipitation and sun times. Reuses shell.qml's
// 5-minute details cache so reopening is instant while keeping fetchProcess
// alive only while the popup is open.
BarMenu {
    id: root

    required property var shell

    readonly property var details: shell.weatherDetails
    property bool loading: false
    property string errorText: ""

    menuWidth: 384
    maxHeight: 420
    contentHeight: contentCol.implicitHeight

    Component.onCompleted: {
        if (!shell.weatherDetails || Date.now() - shell.weatherFetchedAt > 300000)
            refresh();
    }

    function refresh() {
        if (fetchProcess.running)
            return;
        root.loading = true;
        root.errorText = "";
        fetchProcess.running = true;
    }

    function sunText() {
        const sr = root.details && root.details.sunrise ? root.details.sunrise.substring(0, 5)
            : (root.shell.weatherSunrise ? root.shell.weatherSunrise.substring(0, 5) : "--:--");
        const ss = root.details && root.details.sunset ? root.details.sunset.substring(0, 5)
            : (root.shell.weatherSunset ? root.shell.weatherSunset.substring(0, 5) : "--:--");
        return sr + "  ·  " + ss;
    }

    Process {
        id: fetchProcess

        command: ["curl", "-sf", "--max-time", "10", "https://wttr.in/?format=%l|%C|%t|%f|%w|%h|%p|%S|%s"]

        stdout: StdioCollector {
            onStreamFinished: {
                const parsed = BarLogic.parseWeatherDetails(text);
                if (!parsed)
                    return;
                root.shell.weatherDetails = parsed;
                root.shell.weatherFetchedAt = Date.now();
                // Keep the bar readout in sync without waiting for its 30m timer.
                root.shell.weatherCondition = parsed.condition;
                root.shell.weatherTemp = parsed.temp;
                if (parsed.sunrise)
                    root.shell.weatherSunrise = parsed.sunrise;
                if (parsed.sunset)
                    root.shell.weatherSunset = parsed.sunset;
            }
        }

        onExited: function (exitCode) {
            root.loading = false;
            if (exitCode !== 0 && !root.details)
                root.errorText = "wttr.in unreachable";
        }
    }

    component MetricCard: Rectangle {
        id: metric

        property string glyph: ""
        property string label: ""
        property string value: "--"

        Layout.fillWidth: true
        implicitHeight: 60
        radius: 13
        color: Theme.glassCard
        border.width: 1
        border.color: Theme.glassInnerRim

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 11
                rightMargin: 11
            }
            spacing: 10

            Text {
                text: metric.glyph
                color: Theme.textMuted
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 19
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: metric.label
                    color: Theme.textDim
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Text {
                    Layout.fillWidth: true
                    text: metric.value || "--"
                    color: Theme.text
                    elide: Text.ElideRight
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
            }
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
                text: root.shell.weatherIcon()
                color: root.shell.weatherColor()
                font.family: "FiraCode Nerd Font"
                font.pixelSize: 21
            }

            Text {
                text: "Weather"
                color: Theme.text
                font.family: "Inter"
                font.pixelSize: 16
                font.weight: Font.DemiBold
            }

            Rectangle {
                visible: !!(root.details && root.details.location) || root.loading
                implicitWidth: Math.min(160, locLabel.implicitWidth + 16)
                implicitHeight: 24
                radius: 12
                color: "#12ffffff"

                Text {
                    id: locLabel
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - 12)
                    text: root.loading ? "Updating…" : (root.details ? root.details.location : "")
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: "Inter"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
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

        // Error banner
        Rectangle {
            visible: root.errorText !== ""
            width: parent.width
            implicitHeight: visible ? errText.implicitHeight + 14 : 0
            radius: 10
            color: "#20e0788a"
            border.width: 1
            border.color: "#40e0788a"

            Text {
                id: errText
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: 10
                    rightMargin: 10
                }
                text: root.errorText
                color: Theme.bad
                font.family: "Inter"
                font.pixelSize: 12
            }
        }

        // --- Hero temperature card ---
        Rectangle {
            width: parent.width
            height: 82
            radius: 14
            color: Theme.glassCard
            border.width: 1
            border.color: Theme.glassInnerRim

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 14
                    rightMargin: 14
                }
                spacing: 14

                Text {
                    text: root.shell.weatherIcon()
                    color: root.shell.weatherColor()
                    font.family: "FiraCode Nerd Font"
                    font.pixelSize: 42
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    RowLayout {
                        spacing: 8

                        Text {
                            text: root.shell.weatherTemp
                            color: root.shell.weatherColor()
                            font.family: "Inter"
                            font.pixelSize: 30
                            font.weight: Font.Bold
                            font.features: { "tnum": 1 }
                        }

                        Text {
                            visible: !!(root.details && root.details.feelsLike)
                            Layout.alignment: Qt.AlignBottom
                            Layout.bottomMargin: 4
                            text: root.details ? "Feels " + root.details.feelsLike : ""
                            color: Theme.textDim
                            font.family: "Inter"
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.shell.weatherCondition
                        color: Theme.textMuted
                        elide: Text.ElideRight
                        font.family: "Inter"
                        font.pixelSize: 15
                        font.weight: Font.Medium
                    }
                }
            }
        }

        // --- 2x2 metrics grid ---
        GridLayout {
            width: parent.width
            columns: 2
            rowSpacing: 6
            columnSpacing: 6

            MetricCard {
                glyph: "\u{f059d}"
                label: "Wind"
                value: root.details && root.details.wind ? root.details.wind : "--"
            }

            MetricCard {
                glyph: "\u{f058e}"
                label: "Humidity"
                value: root.details && root.details.humidity ? root.details.humidity : "--"
            }

            MetricCard {
                glyph: "\u{f0597}"
                label: "Precipitation"
                value: root.details && root.details.precip ? root.details.precip : "--"
            }

            MetricCard {
                glyph: "\u{f059c}"
                label: "Sun"
                value: root.sunText()
            }
        }
    }
}
