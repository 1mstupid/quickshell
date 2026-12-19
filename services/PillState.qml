pragma Singleton
import QtQuick
import Quickshell
import "BarLayout.js" as BarLayout

// Shared state for the bar pill and the morphing panels (wallpaper and colorscheme pickers,
// app launcher, control drawer, power menu, lockscreen). The bar hides its pill while a panel
// owns it, and the owning panel grows out of the origin pill. The panels that belong to the
// clock grow out of it instead where it is not in the center: a corner (not in the pill style).
QtObject {
    id: root

    // which panel is open: "", "wallpapers", "colorschemes", "applauncher", "clipboard", "focus",
    // "share", "drawer", "powermenu", "layout", or "lock". One at a time, wherever it grows from.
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
    // which of the places the open panel holds: its content gives way to the panel
    readonly property bool cornerOwned: atCorner(owner)
    // the end it holds, "left" or "right", or "" for none
    readonly property string cornerSide: cornerOwned ? placeOf(owner) : ""
    readonly property bool centreOwned: active && !cornerOwned
    // whether the open panel takes over the card of the panel `name`: only from the same
    // place, or else `name` closes back to its own
    function handsOver(name) { return active && atCorner(owner) === atCorner(name) }
    // true from the start of a panel's close until the pill is released: the panel is shrinking
    // back into the pill, so the bar's content returns with it instead of after the morph
    property bool returning: false

    // how long a panel takes to grow out of the pill, and to go back: the same for all of them
    readonly property int morphMs: Math.round(UserSettings.morphMs)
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

    // The morph overshoots and settles like a spring, both ways. On the close the overshoot dips
    // below the pill, so the panels clamp their size at 0 (the card holds at pill size and springs
    // back). The period is the bounce (Qt ignores an amplitude below 1, so it is the only knob).
    readonly property int openEase: Easing.OutElastic
    readonly property real easeAmplitude: 0.3
    readonly property real easePeriod: UserSettings.morphPeriod

    // The card a panel gave up when another panel took the pill. The next panel grows out of
    // it instead of out of the pill, so the two hand over without a pill-sized step. Cleared
    // once nothing owns the pill, so a stale card never starts a later panel.
    property real takeoverW: 0
    property real takeoverH: 0
    onOwnerChanged: if (owner === "") { takeoverW = 0; takeoverH = 0; returning = false }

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

    // the screen the morphing panels live on (first screen for now)
    readonly property var originScreen: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
    readonly property string originName: originScreen ? originScreen.name : ""

    // pill geometry, written by the origin bar through Bindings
    // the gap between the bar and the screen edge it sits on (the top, or the bottom)
    property real pillTop: 8
    property real pillWidth: 120
    // how wide the open panel's card is right now, written by the panel that holds the pill; the
    // side islands are pushed aside by what it has grown past the pill
    property real cardWidth: 0
    // whether the filled strip is cut under the open panel: the bar leaves a gap as wide as the card,
    // and a see-through panel then starts at the screen's edge. Only once the card is wider than the
    // notch it grows from (it grows from and shrinks back to it, which the strip already is), and not
    // for the lock screen, which covers it.
    readonly property bool stripGap: active && owner !== "lock" && cardWidth > originW(owner) + 1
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
    // so ScreenBorder can leave their top (or bottom) border open
    property var barCuts: ({})
    function setBarCuts(screenName, spans) {
        if (!screenName)
            return
        const next = Object.assign({}, barCuts)
        next[screenName] = spans
        barCuts = next
    }
}
