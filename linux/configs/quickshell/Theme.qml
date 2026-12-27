pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "bar-logic.mjs" as BarLogic

// The bar's hand-tuned dark Liquid Glass palette and optics, by role.
// glass-state.mjs rewrites ~/.local/state/initd/glass.json, watched via
// inotify -- no polling, no restart.
//
// No colour easing on purpose: a Behavior on these properties segfaults
// Quickshell 0.2.1 at load -- on the Singleton directly, and with this many
// roles even on an inner Item.
Singleton {
    id: theme

    readonly property var raw: BarLogic.THEME_DEFAULTS
    // Live macOS 27 Liquid Glass intensity slider (0.0 Frosted .. 1.0 Crystal).
    property real glassIntensity: BarLogic.GLASS_DEFAULT_INTENSITY
    readonly property var glass: BarLogic.glassMetrics(glassIntensity)

    readonly property color accent: raw.accent
    readonly property color accentAlt: raw.accentAlt
    readonly property color onAccent: raw.onAccent
    readonly property color text: raw.text
    readonly property color textMuted: raw.textMuted
    readonly property color textDim: raw.textDim
    readonly property color textDisabled: raw.textDisabled
    readonly property color bar: raw.bar
    readonly property color menu: raw.menu
    readonly property color good: raw.good
    readonly property color warn: raw.warn
    readonly property color bad: raw.bad

    // Dynamic Liquid Glass surface & specular highlight tokens driven by
    // glassIntensity so dragging the Control Center slider updates every
    // surface instantaneously at 120 Hz.
    readonly property string glassLabel: glass.label
    readonly property color glassBar: BarLogic.colorWithAlpha(raw.bar, glass.barAlpha)
    readonly property color glassMenu: BarLogic.colorWithAlpha(raw.menu, glass.menuAlpha)
    readonly property color glassCard: BarLogic.colorWithAlpha("#ffffff", glass.cardAlpha)
    readonly property color glassCardHover: BarLogic.colorWithAlpha("#ffffff", glass.cardHoverAlpha)
    readonly property color glassBorder: BarLogic.colorWithAlpha("#ffffff", glass.borderAlpha)
    readonly property color glassInnerRim: BarLogic.colorWithAlpha("#ffffff", glass.innerRimAlpha)
    readonly property color glassSpecTop: BarLogic.colorWithAlpha("#ffffff", glass.specTopAlpha)
    readonly property color glassSpecMid: BarLogic.colorWithAlpha("#ffffff", glass.specMidAlpha)
    readonly property color glassSpecBottom: BarLogic.colorWithAlpha("#dceeff", glass.specBottomAlpha)
    readonly property color glassHighlight: BarLogic.colorWithAlpha("#ffffff", glass.highlightAlpha)
    readonly property color glassHighlightPeak: BarLogic.colorWithAlpha("#f0f7ff", glass.highlightPeakAlpha)

    FileView {
        id: glassFile
        path: Quickshell.env("HOME") + "/.local/state/initd/glass.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: theme.glassIntensity = BarLogic.parseGlassState(text())
        onLoadFailed: theme.glassIntensity = BarLogic.GLASS_DEFAULT_INTENSITY
    }
}
