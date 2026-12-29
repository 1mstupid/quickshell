pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "Skins.js" as Skins

Singleton {
    id: root

    readonly property string configDir: Quickshell.env("HOME") + "/.config"
    property int _barStateLoads: 0
    readonly property bool barStateReady: _barStateLoads >= 2
    Timer {
        running: !root.barStateReady
        interval: 1000
        onTriggered: root._barStateLoads = 2
    }

    // The background is not taken from a scheme: near black, or a pale blue while the scheme
    // in use is a light one (`light` in Colorschemes.js).
    property bool light: false
    property color bg: light ? "#EDF4FE" : "#010101"
    property color altbg: "#161b22"
    property color fg: "#c9d1d9"
    property color border: "#30363d"
    property color primary: "#58a6ff"
    property color secondary: "#8b949e"
    property color alert: "#f85149"
    property color disabled: "#484f58"

    readonly property color accent: primary
    readonly property color red: alert
    readonly property color green: secondary
    // WCAG 2.1 relative luminance and high-contrast foreground helper for filled pills/buttons.
    function relLum(c) {
        const col = typeof c === "string" ? Qt.color(c) : c
        const lin = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
        return 0.2126 * lin(col.r) + 0.7152 * lin(col.g) + 0.0722 * lin(col.b)
    }
    function onColor(c) { return relLum(c) > 0.185 ? "#111113" : "#ffffff" }
    // Keep the bindings on a child object: in Qt6 QML, `readonly property color onAccent: ...`
    // alongside `accent` (and `onAlert` alongside `alert`) collides with signal-handler parsing
    // and leaves both properties stuck at default `#000000`.
    QtObject {
        id: contrast
        readonly property color accentFg: root.onColor(root.accent)
        readonly property color alertFg: root.onColor(root.alert)
    }
    readonly property alias onAccent: contrast.accentFg
    readonly property alias onAlert: contrast.alertFg
    // Readable text hierarchy: primary `fg` (1.0), secondary `fgMuted`,
    // and subtle hints/captions/placeholders `fgFaint` (boosted in light mode for WCAG 2.1 contrast).
    readonly property color fgMuted: Qt.alpha(fg, light ? 0.82 : 0.78)
    readonly property color fgFaint: Qt.alpha(fg, light ? 0.68 : 0.64)

    // SF Pro has two optical sizes: Text is drawn for small sizes (looser
    // spacing, larger x-height), Display for 20 px and up. Nearly all the
    // shell's text is 9 to 15 px, so Text is the default and Display is kept for
    // the big figures. Both are the Nerd Font builds, so icon glyphs work in either.
    // They are the `bodyFont` and `displayFont` settings (the defaults are the SF Pro ones above).
    // a skin that names a font wins over the two settings
    readonly property string bodyFont: skin.font !== "" ? skin.font : UserSettings.bodyFont
    readonly property string displayFont: skin.displayFont !== "" ? skin.displayFont : UserSettings.displayFont
    readonly property string fontFamily: bodyFont
    readonly property string fontFamilyAlt: bodyFont
    // proportional face for titles and labels; glyph icons stay on fontFamily
    readonly property string fontFamilySans: bodyFont
    // numbers and times
    readonly property string fontFamilyNum: bodyFont
    // text at 20 px and up: the timer readouts and the big totals
    readonly property string fontFamilyDisplay: displayFont
    // the lock screen's clock: SF Rounded, bold
    readonly property string fontFamilyRounded: "SFRounded Nerd Font"
    readonly property real autoScale: {
        const s = Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
        const h = s ? s.height : 1080
        return Math.min(Math.max(h / 1080, 0.75), 2.5)
    }

    readonly property int edgeInset: Math.round(8 * autoScale)
    readonly property real barScale: UserSettings.barScale
    readonly property int fontSize: fs(Math.round(13 * barScale))
    readonly property int iconSize: fs(Math.round(15 * barScale))
    // the three sizes a glyph icon takes anywhere in the shell: small in rows and headers,
    // medium in the bar, large on buttons and tiles. Big figures and art set their own.
    readonly property int iconSm: fs(12)
    readonly property int iconMd: fs(14)
    readonly property int iconLg: fs(16)
    // a glyph that is off: the bar's modules and the volume readout when muted
    readonly property real iconOff: 0.4
    readonly property int moduleHeight: Math.round(26 * barScale)
    // between the modules at the bar's right, and between the tray's icons
    readonly property int moduleGap: Math.round(10 * barScale)
    // 30 px at the default barScale of 0.95; expands to 38 px when the 2-line stacked clock is active
    readonly property int effectiveBarHeight: Math.round(30 * barScale / 0.95)
    readonly property int stackedBarHeight: Math.round(38 * barScale / 0.95)
    readonly property int barClearHeight: (UserSettings.clockModule && UserSettings.clockShows === "stacked")
        ? stackedBarHeight : effectiveBarHeight
    // every corner radius goes through r(), so a skin can square or soften them all at once
    readonly property var skin: Skins.find(UserSettings.skin)
    readonly property real radiusScale: skin.radiusScale
    function r(px) { return px * radiusScale }
    readonly property real cardRadius: r(20)
    // the radius of a pill or a dot, half its size, which a skin can turn square
    function full(size) { return skin.pill ? size / 2 : 0 }
    // a text size, snapped to the skin's bitmap font sizes (unchanged without them)
    function fs(px) { return Skins.snap(px, skin.fontSteps) }
    // solid border on surfaces: enabled by the skin or the Border setting
    readonly property bool outlined: skin.outline || UserSettings.border
    // the border colour of outlined surfaces: the text colour, softened
    readonly property color outlineColor: Qt.alpha(fg, 0.55)
    // the accent glow, which a skin without soft edges turns off
    readonly property bool glow: skin.glow && UserSettings.islandGlow
    // GPU panel/toast drop shadows: off on skins without soft blur (e.g. 16-bit) or when toggled off.
    readonly property bool shadow: !!skin.shadow && UserSettings.panelShadow
    readonly property real shadowStrength: UserSettings.shadowStrength / 100
    // Lighter in light mode and when translucent so shadows never muddy frosted glass surfaces.
    readonly property real shadowOpacity: Math.min(0.85, (light ? 0.22 : 0.45) * (transparent ? 0.72 : 1.0) * shadowStrength)
    readonly property real shadowBlur: Math.min(1.0, 0.48 + 0.17 * shadowStrength)
    readonly property int shadowOffset: Math.round(6 * barScale)
    // Room reserved around Canvas layers so MultiEffect blur and offset never clip.
    readonly property int shadowRoom: shadow ? Math.round(28 * barScale) : 0
    // the same for outline widths, so a skin can thicken every border
    readonly property real borderScale: skin.borderScale
    readonly property real outlineWidth: bw(UserSettings.borderWidth)
    function bw(px) { return px * borderScale }
    // Thickness of the screen-edge border frame in `notch` bar style; shared by ScreenBorder,
    // Notch, and PanelFrame so concave shoulders and outlines join seamlessly on the exact same pixel.
    readonly property real notchFrameT: UserSettings.barStyle === "notch"
        ? (outlined && r(12) === 0 ? outlineWidth : Math.max(2, outlined ? outlineWidth : 2))
        : 0

    // Linearly blends two Qt colours (t = 0 returns a, t = 1 returns b).
    // Used by the Soft skin to derive a unified tonal ladder from the active colourscheme.
    function mix(a, b, t) {
        const c1 = typeof a === "string" ? Qt.color(a) : a
        const c2 = typeof b === "string" ? Qt.color(b) : b
        const k = Math.max(0, Math.min(1, t))
        return Qt.rgba(
            c1.r + (c2.r - c1.r) * k,
            c1.g + (c2.g - c1.g) * k,
            c1.b + (c2.b - c1.b) * k,
            c1.a + (c2.a - c1.a) * k
        )
    }

    // Soft skin tonal ladder & tactile edge tokens.
    // All properties fall back cleanly to the default shell palette when Soft is inactive.
    readonly property bool softSkin: !!skin.soft
    // Bar & notch shell: deep obsidian in dark mode so elevated inner cards pop inside it.
    readonly property color notchBg: softSkin
        ? (light ? mix("#F4F4F6", altbg, 0.20) : mix("#08080A", altbg, 0.12))
        : bg
    // Primary surface for wallpaper cards and windows (derived from active scheme's altbg).
    readonly property color surfaceBg: softSkin
        ? (light ? mix("#F6F6F8", altbg, 0.25) : mix("#18181B", altbg, 0.35))
        : bg
    // Nested elevated surface: tiles, cards inside the notch/settings, active segmented pills.
    readonly property color surfaceElevated: softSkin
        ? (light ? mix("#FFFFFF", surfaceBg, 0.30) : mix(surfaceBg, fg, 0.07))
        : Qt.alpha(fg, 0.06)
    // Hovered elevated surface.
    readonly property color surfaceHover: softSkin
        ? (light ? mix("#FFFFFF", fg, 0.04) : mix(surfaceBg, fg, 0.12))
        : Qt.alpha(fg, 0.10)
    // Recessed well for segmented control tracks and slider beds.
    readonly property color surfaceRecessed: softSkin
        ? (light ? Qt.alpha(fg, 0.07) : mix("#0C0C0E", surfaceBg, 0.45))
        : Qt.alpha(fg, 0.08)
    // Crisp 1px architectural hairline ("depth without shadows") and stronger control edge.
    readonly property color surfaceBorder: softSkin
        ? Qt.alpha(fg, light ? 0.11 : 0.09)
        : Qt.alpha(fg, 0.08)
    readonly property color surfaceBorderStrong: softSkin
        ? Qt.alpha(fg, light ? 0.18 : 0.15)
        : Qt.alpha(fg, 0.14)
    // Subtle top inner specular rim for Soft surfaces.
    readonly property color surfaceHighlight: softSkin
        ? Qt.alpha("#ffffff", light ? 0.65 : 0.06)
        : "transparent"

    // Transparency & Liquid glass tokens: solid opaque (1.0) when Transparency is off;
    // frosted translucency when on; deeper translucency + specular glass rim when Liquid glass is also on.
    readonly property bool transparent: UserSettings.transparency
    readonly property bool glass: UserSettings.transparency && UserSettings.liquidGlass
    readonly property real surfaceAlpha: glass ? 0.60 : transparent ? 0.76 : 1.0
    readonly property real barAlpha: glass ? 0.66 : transparent ? 0.78 : 1.0


    FileView {
        path: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-mode"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const m = text().trim()
            if (m === "light" || m === "dark")
                root.light = (m === "light")
        }
    }

    FileView {
        path: root.configDir + "/../.local/state/colors.ini"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.parseIni(text())
    }

    function parseIni(t) {
        const map = {}
        for (const line of t.split("\n")) {
            const m = line.match(/^\s*([A-Za-z-]+)\s*=\s*(#[0-9a-fA-F]{3,8})/)
            if (m)
                map[m[1]] = m[2]
        }
        // if (map["background"]) bg = map["background"]
        if (map["background-alt"]) altbg = map["background-alt"]
        if (map["foreground"]) fg = map["foreground"]
        if (map["border"]) border = map["border"]
        if (map["primary"]) primary = map["primary"]
        if (map["secondary"]) secondary = map["secondary"]
        if (map["alert"]) alert = map["alert"]
        if (map["disabled"]) disabled = map["disabled"]
        // Keep light/dark polarity consistent with the active palette so dark ink
        // (e.g. monochrome light `#1a1a1a`) never collides with dark fallback surfaces.
        if (map["background"] && map["foreground"]) {
            light = relLum(map["background"]) > relLum(map["foreground"])
        } else if (map["background-alt"] && map["foreground"]) {
            light = relLum(map["background-alt"]) > relLum(map["foreground"])
        } else if (map["foreground"]) {
            light = relLum(map["foreground"]) < 0.25
        }
    }

    // Live-preview snapshot / apply / restore used by ColorschemePicker and WallpaperPicker.
    // Serialize every QColor to an immutable string: in Qt6 QML V4, storing `property color`
    // directly captures a live value-type reference that mutates when `applyPreview()` writes
    // the property, leaving `restore()` with stale preview colors (e.g. dark fg on dark bg).
    function snapshot() {
        return {
            light: Boolean(light),
            altbg: String(altbg),
            fg: String(fg),
            border: String(border),
            primary: String(primary),
            secondary: String(secondary),
            alert: String(alert),
            disabled: String(disabled)
        }
    }

    function applyPreview(palette, isLight) {
        if (!palette || palette.length < 8)
            return
        light = !!isLight
        altbg = palette[1]
        fg = palette[2]
        border = palette[3]
        primary = palette[4]
        secondary = palette[5]
        alert = palette[6]
        disabled = palette[7]
    }

    function restore(snap) {
        if (!snap)
            return
        light = snap.light
        altbg = snap.altbg
        fg = snap.fg
        border = snap.border
        primary = snap.primary
        secondary = snap.secondary
        alert = snap.alert
        disabled = snap.disabled
    }
}
