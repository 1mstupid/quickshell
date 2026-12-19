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
    readonly property real barScale: 0.95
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
    readonly property int effectiveBarHeight: 30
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
    // the same for outline widths, so a skin can thicken every border
    readonly property real borderScale: skin.borderScale
    readonly property real outlineWidth: bw(UserSettings.borderWidth)
    function bw(px) { return px * borderScale }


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
    }
}
