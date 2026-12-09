import QtQuick
import "../../services"

// Notch outline: flat top flush with the screen edge, rounded bottom corners,
// and optional concave shoulders that flare out to the sides. The body is
// bodyWidth x bodyHeight. A shoulder adds to the width on its side, so the
// body starts at x = bodyX. Content should be placed inside the body.
// With the `pill` setting it is a pill instead: all four corners round and no
// shoulders, for a bar that floats clear of the screen edge (see Bar.topGap).
// With the "bar" style the screen's top is a filled strip (see Bar), so the shoulders flare
// from the strip's lower edge instead, and a panel reads as part of the strip.
Canvas {
    id: notch

    property real bodyWidth: 0
    property real bodyHeight: 0
    property real shoulder: 10
    property real corner: UserSettings.cornerRadius
    property bool leftShoulder: true
    property bool rightShoulder: true
    // a square bottom corner, for a notch flush with that side of the screen
    property bool bottomLeftSquare: false
    property bool bottomRightSquare: false
    // a rounded top corner, for an island's outer side, which does not sit on the screen's edge
    property bool topLeftRound: false
    property bool topRightRound: false
    // translucent under the Liquid glass setting, so a compositor blur behind the shape shows through
    property color fillColor: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 1)

    // false where there is no filled strip behind the notch, as on the lock screen
    property bool inBar: true

    readonly property bool asPill: UserSettings.pill
    readonly property bool asBar: inBar && UserSettings.filledBar
    // a bar at the bottom: drawn upside down, so the flat side is on the bottom edge
    readonly property bool atBottom: UserSettings.atBottom
    // a pill has no shoulders, so its body starts at x = 0
    readonly property real bodyX: leftShoulder && !asPill ? shoulder : 0

    width: bodyWidth + bodyX + (rightShoulder && !asPill ? shoulder : 0)
    height: bodyHeight

    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onFillColorChanged: requestPaint()
    onAsPillChanged: requestPaint()
    onAsBarChanged: requestPaint()
    onAtBottomChanged: requestPaint()
    onTopLeftRoundChanged: requestPaint()
    onTopRightRoundChanged: requestPaint()
    // a panel can animate its corner while it morphs
    onCornerChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        const w = bodyWidth, h = bodyHeight
        ctx.reset()
        if (atBottom) {
            ctx.translate(0, h)
            ctx.scale(1, -1)
        }
        ctx.translate(bodyX, 0)
        ctx.beginPath()
        if (asPill) {
            // never past half the shorter side, or a small pill would fold over itself
            const r = Math.min(corner, w / 2, h / 2)
            ctx.moveTo(r, 0)
            ctx.lineTo(w - r, 0)
            ctx.quadraticCurveTo(w, 0, w, r)
            ctx.lineTo(w, h - r)
            ctx.quadraticCurveTo(w, h, w - r, h)
            ctx.lineTo(r, h)
            ctx.quadraticCurveTo(0, h, 0, h - r)
            ctx.lineTo(0, r)
            ctx.quadraticCurveTo(0, 0, r, 0)
            ctx.closePath()
            ctx.fillStyle = String(fillColor)
            ctx.fill()
            return
        }
        // the edge the shoulders flare from: the screen's, or the filled strip's lower one
        const edge = asBar ? Theme.effectiveBarHeight : 0
        // how far the body reaches past that edge
        const drop = Math.max(0, h - edge)
        // a see-through fill starts at the edge, or it would darken where it overlaps the strip
        const top = asBar && fillColor.a < 1 ? edge : 0
        if (h <= top)
            return
        // still inside the strip: a plain block, which cannot be told from the strip
        if (drop === 0) {
            ctx.fillStyle = String(fillColor)
            ctx.fillRect(0, top, w, h - top)
            return
        }
        const r = Math.min(corner, w / 2, drop / 2)
        // in the strip, the shoulders grow in as the body comes out of it
        const s = asBar ? Math.min(shoulder, drop - r) : shoulder
        ctx.moveTo(topLeftRound ? r : 0, top)
        ctx.lineTo(topRightRound ? w - r : w, top)
        if (topRightRound)
            ctx.quadraticCurveTo(w, top, w, top + r)
        if (rightShoulder) {
            ctx.lineTo(w, edge)
            ctx.lineTo(w + s, edge)
            ctx.quadraticCurveTo(w, edge, w, edge + s)
        }
        ctx.lineTo(w, h - r)
        if (bottomRightSquare)
            ctx.lineTo(w, h)
        else
            ctx.quadraticCurveTo(w, h, w - r, h)
        if (bottomLeftSquare) {
            ctx.lineTo(0, h)
        } else {
            ctx.lineTo(r, h)
            ctx.quadraticCurveTo(0, h, 0, h - r)
        }
        if (leftShoulder) {
            ctx.lineTo(0, edge + s)
            ctx.quadraticCurveTo(0, edge, -s, edge)
            ctx.lineTo(0, edge)
        } else if (topLeftRound) {
            ctx.lineTo(0, top + r)
            ctx.quadraticCurveTo(0, top, r, top)
        }
        ctx.closePath()
        ctx.fillStyle = String(fillColor)
        ctx.fill()
    }
}
