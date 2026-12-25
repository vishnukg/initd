import QtQuick

// Refined dark-mode macOS 27 Liquid Glass surface paired with Hyprland 0.57's
// native `haze` pearlescent blur behind the window:
//   1. Adaptive deep obsidian glass body (scaled by Theme.glassIntensity)
//   2. Whisper-subtle overhead luminance sheen (never milky grey on dark themes)
//   3. Single razor-thin hairline outer rim (borderless option for the top bar)
//   4. Feathered 1px top specular catch-light along the upper glass edge
//
// Built from pure QtQuick items (zero shaders, zero idle timers), so idle GPU
// draw stays unchanged while floating panels read as sleek dark glass.
Rectangle {
    id: glass

    // "menu" (popups, Control Center, Spotlight, OSD, notifications) or "bar"
    property string surfaceKind: "menu"
    property color tintColor: surfaceKind === "bar" ? Theme.glassBar : Theme.glassMenu
    property color rimColor: Theme.glassBorder
    property real sheenScale: 1.0
    property bool showInnerRim: true

    color: tintColor
    border.width: surfaceKind === "bar" ? 0 : 1
    border.color: rimColor
    clip: true

    // Whisper-subtle overhead glass luminance reflection.
    // Declared in the base component at z: 0 so it paints above tintColor and
    // beneath consumer children.
    Rectangle {
        visible: glass.sheenScale > 0
        anchors.fill: parent
        anchors.margins: glass.border.width
        radius: Math.max(0, glass.radius - glass.border.width)
        opacity: glass.sheenScale
        gradient: Gradient {
            GradientStop { position: 0.00; color: Theme.glassSpecTop }
            GradientStop { position: 0.24; color: Theme.glassSpecMid }
            GradientStop { position: 0.60; color: "transparent" }
            GradientStop { position: 1.00; color: Theme.glassSpecBottom }
        }
    }

    // Crisp 1px top specular catch-light feathering out cleanly before corners.
    Rectangle {
        visible: glass.showInnerRim && glass.width > 36
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            topMargin: glass.border.width
            leftMargin: Math.min(glass.radius * 0.85, glass.width * 0.22)
            rightMargin: Math.min(glass.radius * 0.85, glass.width * 0.22)
        }
        height: 1
        opacity: glass.sheenScale
        z: 100
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.00; color: "transparent" }
            GradientStop { position: 0.18; color: Theme.glassHighlight }
            GradientStop { position: 0.50; color: Theme.glassHighlightPeak }
            GradientStop { position: 0.82; color: Theme.glassHighlight }
            GradientStop { position: 1.00; color: "transparent" }
        }
    }
}
