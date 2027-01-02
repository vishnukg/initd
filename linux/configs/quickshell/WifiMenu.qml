import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import "bar-logic.mjs" as BarLogic

// Wi-Fi dropdown anchored to the bar's Wi-Fi item: on/off switch, the networks
// in range (click to connect or disconnect) and NetworkManager's editor. Scans
// only while this lazily loaded popup is alive.
BarMenu {
    id: root

    required property var device

    readonly property var networks: root.device
        ? BarLogic.wifiNetworkList(root.device.networks.values) : []

    menuWidth: 396
    maxHeight: 540
    contentHeight: menuColumn.implicitHeight

    Component.onCompleted: if (root.device) root.device.scannerEnabled = true
    Component.onDestruction: if (root.device) root.device.scannerEnabled = false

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

    Column {
        id: menuColumn

        width: parent.width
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
            height: visible ? Math.min(networkList.implicitHeight, 372) : 0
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
