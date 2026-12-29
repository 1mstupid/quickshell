pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "BarLayout.js" as BarLayout

// Shared state for the bar pill and the morphing panels (wallpaper and colorscheme pickers,
// app launcher, control drawer, power menu, lockscreen). The bar hides its pill while a panel
// owns it, and the owning panel grows out of the origin pill. The panels that belong to the
// clock grow out of it instead where it is not in the center: a corner (not in the pill style).
Singleton {
    id: root

    // Global bar visibility shared across all monitor Bar instances (`qs ipc call bar toggle`).
    property bool barShown: true
    function toggleBar() {
        if (!FocusMode.active)
            barShown = !barShown
    }

    IpcHandler {
        target: "bar"
        function toggle(): void { root.toggleBar() }
    }

    // which panel is open: "", "wallpapers", "colorschemes", "applauncher", "clipboard", "record",
    // "notify", "share", "drawer", "powermenu", "layout", "ophelia", "tray", "music", "planner",
    // "rss", or "lock". One at a time, wherever it grows from.
    property string owner: ""
    readonly property bool active: owner !== ""

    // the panels that open from the clock
    readonly property var clockPanels: ["drawer", "powermenu"]
    // the clock's side of the bar: "left", "center" or "right"
    readonly property string clockSide: BarLayout.sideOf("clock", UserSettings.clockSide,
        UserSettings.barStyle)
    // where its panels grow from: its side in a corner, or the center with islands (the pill style, or
    // the notch's), where the islands stay as they are and one notch holds every panel
    readonly property string clockPlace: UserSettings.pill || (UserSettings.islands && !UserSettings.filledBar) ? "center" : clockSide
    function placeOf(name) { return clockPanels.includes(name) ? clockPlace : "center" }
    // whether the panel grows from an end of the bar: a corner, or a side island
    function atCorner(name) { return placeOf(name) !== "center" }
    // the top of a card `h` tall in a window `parentH` tall: it starts level with the pill, which
    // is pillTop in from the edge the bar sits on
    function cardY(h, parentH) {
        return UserSettings.atBottom ? parentH - pillTop - h : pillTop
    }
    // the left edge of a card `w` wide, on a screen `screenW` wide, that grows from there
    function cardX(name, w, screenW) {
        const place = placeOf(name)
        return place === "left" ? clockEdge : place === "right" ? screenW - clockEdge - w
            : (screenW - w) / 2
    }
    // True while any standalone flush PanelFrame is open on the bar's edge.
    readonly property bool barEdgePanel: {
        const e = UserSettings.atBottom ? "bottom" : "top"
        for (const k in panelCuts)
            if (panelCuts[k]?.edge === e)
                return true
        return false
    }
    // Width of the widest active flush PanelFrame on the bar's edge (0 when none).
    readonly property real barEdgePanelW: {
        const e = UserSettings.atBottom ? "bottom" : "top"
        let w = 0
        for (const k in panelCuts)
            if (panelCuts[k]?.edge === e)
                w = Math.max(w, panelCuts[k].length)
        return w
    }
    // Any flush bar-edge PanelFrame owns the bar centre pill so it hides cleanly
    // and pushes side islands outward as the panel expands.
    readonly property bool cornerOwned: false
    readonly property string cornerSide: ""
    readonly property bool centreOwned: barEdgePanel && !UserSettings.filledBar
    // whether the open panel takes over the card of the panel `name`: only from the same
    // place, or else `name` closes back to its own
    function handsOver(name) { return false }
    // true from the start of a panel's close until the pill is released: the panel is shrinking
    // back into the pill, so the bar's content returns with it instead of after the morph
    property bool returning: false

    // how long a panel takes to grow out of the pill (and a shorter, non-elastic close)
    readonly property int morphMs: Math.round(UserSettings.morphMs)
    readonly property int closeMs: Math.max(80, Math.round(morphMs * 0.7))
    // the lock screen's fade-in and reversed unlock: longer, so the elastic bounce reads
    readonly property int lockMs: 420
    // how far the pill drops in the lock state; the bar's pill drops by the same amount while locked.
    // Only the pill style floats: the notch and the bar are on the screen's edge and stay there.
    readonly property int lockDrop: UserSettings.pill ? 20 : 0
    // true from the lock until the centre clock lands back on the bar: the bar's pill sits dropped
    property bool pillDropped: false
    // true while the lock waits for the open panels to close back into the pill
    property bool locking: false
    // the bar pill's landing bounce: an amplitude of 2 overshoots about 17 px on the 20 px drop
    readonly property real pillAmplitude: 2.0

    // Elastic spring on open only; close uses a shorter OutCubic so panels dismiss crisply.
    readonly property int openEase: Easing.OutElastic
    readonly property int closeEase: Easing.OutCubic
    readonly property real easeAmplitude: 0.3
    readonly property real easePeriod: UserSettings.morphPeriod

    // Brief status text shown inside the center pill (e.g. "Copied" for 1 s).
    property string flashText: ""
    readonly property bool flashShown: flashText !== ""
    Timer {
        id: _flashTimer
        interval: 1000
        onTriggered: root.flashText = ""
    }
    function flash(text, ms) {
        flashText = text
        _flashTimer.interval = ms ?? 1000
        _flashTimer.restart()
    }

    // The card a panel gave up when another panel took the pill. The next panel grows out of
    // it instead of out of the pill, so the two hand over without a pill-sized step. Cleared
    // once nothing owns the pill, so a stale card never starts a later panel.
    property real takeoverW: 0
    property real takeoverH: 0
    property var _lockedScreen: null
    onOwnerChanged: {
        if (owner === "") {
            takeoverW = 0
            takeoverH = 0
            returning = false
            _lockedScreen = null
        } else if (!_lockedScreen) {
            _lockedScreen = focusedScreen
        }
    }

    // A panel asks for the pill with its name. A switch always goes through at once: the
    // panel giving way hands its card over (giveWay), so a quick switch does not cut a morph
    // short and nothing waits. Refusing it would drop the keypress instead.
    function claim(name) {
        owner = name
        returning = false
        return true
    }

    // the width of the notch a panel grows from
    function originW(name) { return atCorner(name) ? cornerWidth : pillWidth }

    // the size a panel starts growing from, read once by the panel that opens: the card it
    // takes over, else its notch. The centre panels need not give their name.
    function takeOver(name) {
        const from = takeoverW > 0 ? { w: takeoverW, h: takeoverH, taken: true }
                                   : { w: originW(name), h: pillHeight, taken: false }
        takeoverW = 0
        takeoverH = 0
        return from
    }

    // Primary screen for desktop wallpaper widgets (stays fixed on screens[0]).
    readonly property var primaryScreen: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
    // Monitor currently focused in Hyprland, falling back to primaryScreen.
    readonly property var focusedScreen: {
        const name = Hyprland.focusedMonitor?.name ?? ""
        if (name !== "") {
            for (let i = 0; i < Quickshell.screens.length; i++) {
                if (Quickshell.screens[i].name === name)
                    return Quickshell.screens[i]
            }
        }
        return primaryScreen
    }
    // Screen for interactive panels, toasts, and the active bar pill: follows the focused
    // monitor, held steady while a panel owns the pill so open overlays never jump screens.
    readonly property var originScreen: _lockedScreen ?? focusedScreen
    readonly property string originName: originScreen ? originScreen.name : ""

    // pill geometry, written by the origin bar through Bindings
    // the gap between the bar and the screen edge it sits on (the top, or the bottom)
    property real pillTop: 8
    property real pillWidth: 120
    // how wide the open panel's card is right now, written by the panel that holds the pill; the
    // side islands are pushed aside by what it has grown past the pill
    property real cardWidth: 0
    // Filled bar stays solid and uncut now that overlays float cleanly clear of it.
    readonly property bool stripGap: false
    property real pillHeight: 30
    // where the bar clock's centre is across the screen, written by the origin bar: the lock
    // screen's clock leaves from there and lands there
    property real clockX: 0
    // the width of the notch or island at the clock's end of the bar, and how far its outer
    // edge is from that side of the screen (0 in a corner, the X offset on a floating bar),
    // written by the origin bar
    property real cornerWidth: 0
    property real clockEdge: 0
    // per-screen [x, width] spans along the bar edge covered by notch islands/panels,
    // so ScreenBorder can leave their tops open. `cutsRevision` bumps on every update so
    // ScreenBorder's Canvas always repaints when a notch resizes.
    property var barCuts: ({})
    // Active flush edge-panel cuts on any edge: { top: [[x,w]], bottom: [[x,w]], left: [[y,h]], right: [[y,h]] }
    property var panelCuts: ({})
    property int cutsRevision: 0

    function setBarCuts(screenName, spans) {
        if (!screenName)
            return
        const next = Object.assign({}, barCuts)
        next[screenName] = spans
        barCuts = next
        cutsRevision++
    }

    function setPanelCut(key, edge, start, length, screenName) {
        if (!key)
            return
        const next = Object.assign({}, panelCuts)
        if (!edge || length <= 0)
            delete next[key]
        else
            next[key] = { edge: edge, start: start, length: length, screenName: screenName || "" }
        panelCuts = next
        cutsRevision++
    }
}
