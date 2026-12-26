import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import "bar-logic.mjs" as BarLogic

// Wi-Fi dropdown anchored to the bar's Wi-Fi item: on/off switch, the networks
// in range (click to connect or disconnect) and NetworkManager's editor, in the
// same frosted cards as AudioMenu.qml.
Scope {
    id: root

    required property var anchorItem
    required property var barWindow
    // The Wi-Fi adapter (null without one), found once in shell.qml.
    required property var device

    readonly property var networks: root.opened && root.device
        ? BarLogic.wifiNetworkList(root.device.networks.values) : []
    property bool opened: false

    // Scan only while the menu is open, never in the background.
    onOpenedChanged: if (root.device) root.device.scannerEnabled = root.opened
    // The bar goes away with its monitor, possibly with the menu still open.
    Component.onDestruction: if (root.opened && root.device) root.device.scannerEnabled = false

    function open() {
        root.opened = true;
    }

    function close() {
        root.opened = false;
    }

    function networkTag(network) {
        if (network.connected)
            return "Connected";
        if (network.stateChanging)
            return "Connecting…";
        return network.known ? "Saved" : "";
    }

    function activate(network) {
        if (network.connected) {
            network.disconnect();
            return;
        }
        // A secured network not yet saved: NetworkManager asks nm-applet
        // (running headless as its secret agent) for the password in a dialog,
        // which needs the keyboard this menu is holding.
        if (!network.known && network.security !== WifiSecurityType.Open)
            root.close();
        network.connect();
    }

    LazyLoader {
        active: root.opened

        PopupWindow {
            id: popup

            visible: true
            color: "transparent"
            grabFocus: true
            implicitWidth: 396
            implicitHeight: menuColumn.implicitHeight + 24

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
                    id: menuColumn

                    anchors {
                        top: parent.top
                        left: parent.left
                        right: parent.right
                        margins: 12
                    }
                    spacing: 10

                    // --- Header ---
                    RowLayout {
                        width: parent.width
                        spacing: 8

                        WifiIcon {
                            size: 24
                            color: Networking.wifiEnabled ? Theme.accent : Theme.textDisabled
                            off: !Networking.wifiEnabled
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "Wi-Fi"
                            color: Theme.text
                            font.family: "Inter"
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                        }

                        ToggleSwitch {
                            on: Networking.wifiEnabled
                            onToggled: Networking.wifiEnabled = !Networking.wifiEnabled
                        }
                    }

                    Text {
                        visible: !Networking.wifiEnabled || root.networks.length === 0
                        width: parent.width
                        topPadding: 12
                        bottomPadding: 12
                        horizontalAlignment: Text.AlignHCenter
                        text: !Networking.wifiEnabled ? "Wi-Fi is off" : "Looking for networks…"
                        color: Theme.textDim
                        font.family: "Inter"
                        font.pixelSize: 12
                    }

                    // --- Networks in range ---
                    Flickable {
                        visible: Networking.wifiEnabled && root.networks.length > 0
                        width: parent.width
                        height: Math.min(networkList.implicitHeight, 372)
                        contentHeight: networkList.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: networkList
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: ScriptModel {
                                    values: root.networks
                                }

                                delegate: MenuRow {
                                    id: networkRow
                                    required property var modelData
                                    width: networkList.width
                                    drawnIcon: WifiIcon {
                                        size: 21
                                        color: networkRow.iconColor
                                        strength: networkRow.modelData.signalStrength
                                    }
                                    label: modelData.name
                                    tag: root.networkTag(modelData)
                                    trailing: modelData.security === WifiSecurityType.Open ? "" : "\u{f033e}"
                                    checked: modelData.connected
                                    onActivated: root.activate(modelData)
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: "#18ffffff"
                    }

                    MenuRow {
                        width: parent.width
                        icon: "\u{f0493}"
                        label: "Network settings…"
                        onActivated: {
                            Quickshell.execDetached(["nm-connection-editor"]);
                            root.close();
                        }
                    }
                }
            }
        }
    }
}
