import QtQuick
import QtQuick.Shapes
import "bar-logic.mjs" as BarLogic

// The Wi-Fi symbol for the bar and WifiMenu: a rounded fan whose outer arcs
// fade as the signal weakens. Drawn rather than a Nerd Font glyph: the font's
// fan has square-cut ends, its rounded one is thin, and neither has levels.
Item {
    id: root

    property real size: 22
    property color color: Theme.text
    // 0..1. Defaults to full, for places that show the symbol and no reading.
    property real strength: 1
    // Radio off: every arc faded, with a slash across.
    property bool off: false

    readonly property real fraction: BarLogic.signalFraction(root.strength)
    readonly property color faded: Qt.alpha(root.color, root.color.a * 0.3)

    implicitWidth: size
    implicitHeight: size * 0.75

    // Drawn on a 24x18 grid and scaled; the curve renderer stays sharp at any
    // scale, fractional monitor scales included.
    Shape {
        anchors.centerIn: parent
        width: 24
        height: 18
        scale: root.size / 24
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: !root.off && root.fraction >= 0.6 ? root.color : root.faded
            strokeWidth: 2.5
            capStyle: ShapePath.RoundCap
            fillColor: "transparent"
            PathSvg { path: "M2.1 6.1 A14 14 0 0 1 21.9 6.1" }
        }

        ShapePath {
            strokeColor: !root.off && root.fraction >= 0.35 ? root.color : root.faded
            strokeWidth: 2.5
            capStyle: ShapePath.RoundCap
            fillColor: "transparent"
            PathSvg { path: "M5.64 9.64 A9 9 0 0 1 18.36 9.64" }
        }

        // Filled only: a stroke in the same faded colour would overlap the fill
        // and show as a brighter rim, so the rounding is in the path.
        ShapePath {
            strokeWidth: -1
            fillColor: root.off ? root.faded : root.color
            PathSvg { path: "M8.55 13.25 A4.9 4.9 0 0 1 15.45 13.25 Q15.8 13.6 15.45 13.98 L12.4 17.2 Q12 17.6 11.6 17.2 L8.55 13.98 Q8.2 13.6 8.55 13.25 Z" }
        }

        ShapePath {
            strokeColor: root.off ? root.color : "transparent"
            strokeWidth: 2.2
            capStyle: ShapePath.RoundCap
            fillColor: "transparent"
            PathSvg { path: "M4.2 1.8 L19.8 16.2" }
        }
    }
}
