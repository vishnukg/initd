import QtQuick
import Quickshell

// Shared Liquid Glass popup shell for bar-anchored dropdowns (Weather, Docker,
// System Monitor, Audio, Wi-Fi). Hosted inside a single shell-level LazyLoader
// so closed menus allocate zero QML items, processes, or bindings.
PopupWindow {
    id: menu

    required property var anchorItem
    property int menuWidth: 396
    property int maxHeight: 640
    property int padding: 12
    // BarItem's bottom sits at screen y=39 (4px bar margin + 35px inner bottom),
    // so a 13px transparent gap places the card's top edge at y=52 -- aligned
    // to the pixel with QuickSettings and CalendarPopup.
    property int gap: 13
    property real contentHeight: contentHost.childrenRect.height
    property bool isClosing: false
    default property alias content: contentHost.data
    signal dismissed()

    readonly property int cardHeight: Math.min(Math.max(48, Math.ceil(contentHeight) + padding * 2), maxHeight)

    function close() {
        if (isClosing)
            return;
        isClosing = true;
        dismissed();
    }

    visible: true
    color: "transparent"
    grabFocus: true
    implicitWidth: menuWidth
    implicitHeight: cardHeight + gap

    Component.onCompleted: enterAnim.restart()

    onVisibleChanged: {
        if (!visible)
            close();
    }

    anchor {
        // `item` alone: it implies the window, and setting `window` as well
        // clears `item`, which crashes Quickshell 0.2.1 (fixed in 0.3.1).
        item: menu.anchorItem
        edges: Edges.Bottom
        gravity: Edges.Bottom
        adjustment: PopupAdjustment.SlideX | PopupAdjustment.FlipY
    }

    ParallelAnimation {
        id: enterAnim
        NumberAnimation { target: cardRoot; property: "opacity"; from: 0; to: 1; duration: 115; easing.type: Easing.OutCubic }
        NumberAnimation { target: cardRoot; property: "scale"; from: 0.97; to: 1.0; duration: 145; easing.type: Easing.OutCubic }
        NumberAnimation { target: cardRoot; property: "y"; from: menu.gap - 5; to: menu.gap; duration: 145; easing.type: Easing.OutCubic }
    }

    GlassSurface {
        id: cardRoot

        y: menu.gap
        width: parent.width
        height: menu.cardHeight
        radius: 18
        transformOrigin: Item.Top

        focus: true
        Keys.onEscapePressed: menu.close()

        Item {
            id: contentHost
            anchors {
                fill: parent
                margins: menu.padding
            }
        }
    }
}
