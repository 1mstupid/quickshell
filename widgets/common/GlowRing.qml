import QtQuick
import "../../services"

// An accent glow just inside the edge of the surface it sits on, and a hairline in the text
// colour along that edge. A skin with outlines has a solid border there instead (Theme.outlineColor). It follows the surface's rounded corners (`topLeft` and the others,
// in px). The `edge...` flags say which sides are drawn: a side that lies on the screen's edge has none.
// Put it above the surface and under what is on it. Off with the Glow setting.
Canvas {
    id: root

    // the corners of the surface it sits on
    property real topLeft: 0
    property real topRight: 0
    property real bottomRight: 0
    property real bottomLeft: 0
    property bool edgeTop: true
    property bool edgeRight: true
    property bool edgeBottom: true
    property bool edgeLeft: true
    // the glow's strongest alpha at the edge, and how far in it reaches
    property real strength: 0.28
    property real spread: 8
    property bool hairline: true
    // how far in from a side the glow and hairline fade out, in px, so they end softly where the
    // surface meets another instead of stopping dead
    property real fadeLeft: 0
    property real fadeRight: 0

    // bound here, so a colorscheme change repaints it
    readonly property color accentColor: Theme.accent
    readonly property color textColor: Theme.fg
    readonly property bool glowOn: Theme.glow
    readonly property bool outlined: Theme.outlined
    readonly property color outlineColor: Theme.outlineColor
    readonly property real outlineWidth: Theme.outlineWidth

    anchors.fill: parent
    visible: glowOn || outlined

    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onAccentColorChanged: requestPaint()
    onTextColorChanged: requestPaint()
    onGlowOnChanged: requestPaint()
    onOutlinedChanged: requestPaint()
    onOutlineColorChanged: requestPaint()
    onOutlineWidthChanged: requestPaint()
    onStrengthChanged: requestPaint()
    onSpreadChanged: requestPaint()
    onHairlineChanged: requestPaint()
    onFadeLeftChanged: requestPaint()
    onFadeRightChanged: requestPaint()
    onTopLeftChanged: requestPaint()
    onTopRightChanged: requestPaint()
    onBottomRightChanged: requestPaint()
    onBottomLeftChanged: requestPaint()
    onEdgeTopChanged: requestPaint()
    onEdgeRightChanged: requestPaint()
    onEdgeBottomChanged: requestPaint()
    onEdgeLeftChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    // a rounded rectangle, each corner clamped so a small surface does not fold over itself
    // `more` rounds the corners further (the glow's, not the hairline's): the glow's inner edge is
    // the outline moved in, which turns a small corner square, so its corners are rounder than the shape's
    function trace(ctx, x, y, w, h, more) {
        const m = Math.min(w, h) / 2
        const tl = topLeft > 0 ? Math.min(topLeft + more, m) : 0
        const tr = topRight > 0 ? Math.min(topRight + more, m) : 0
        const br = bottomRight > 0 ? Math.min(bottomRight + more, m) : 0
        const bl = bottomLeft > 0 ? Math.min(bottomLeft + more, m) : 0
        ctx.beginPath()
        ctx.moveTo(x + tl, y)
        ctx.lineTo(x + w - tr, y)
        ctx.quadraticCurveTo(x + w, y, x + w, y + tr)
        ctx.lineTo(x + w, y + h - br)
        ctx.quadraticCurveTo(x + w, y + h, x + w - br, y + h)
        ctx.lineTo(x + bl, y + h)
        ctx.quadraticCurveTo(x, y + h, x, y + h - bl)
        ctx.lineTo(x, y + tl)
        ctx.quadraticCurveTo(x, y, x + tl, y)
        ctx.closePath()
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        if (width <= 0 || height <= 0)
            return
        // a side with no glow is moved out past the surface, where the clip hides it
        const out = spread * 2 + 4
        const x = edgeLeft ? 0 : -out
        const y = edgeTop ? 0 : -out
        const w = width - x - (edgeRight ? 0 : -out)
        const h = height - y - (edgeBottom ? 0 : -out)

        // a skin's border: the inner half of a stroke twice as wide, so the corners and a side
        // that lies on the screen's edge (moved out past the surface) are cut by the clip
        if (outlined) {
            ctx.save()
            trace(ctx, 0, 0, width, height, 0)
            ctx.clip()
            ctx.lineWidth = 2 * outlineWidth
            ctx.strokeStyle = String(outlineColor)
            trace(ctx, x, y, w, h, 0)
            ctx.stroke()
            ctx.restore()
            return
        }

        ctx.save()
        trace(ctx, 0, 0, width, height, 0)
        ctx.clip()
        // wide, faint strokes first: each pass adds to the ones before, so the glow is
        // strongest at the edge and fades inwards. Half of each stroke is outside the clip.
        const steps = 16
        const alpha = 1 - Math.pow(1 - strength, 1 / steps)
        ctx.strokeStyle = String(Qt.alpha(accentColor, alpha))
        for (let i = steps; i >= 1; i--) {
            ctx.lineWidth = 2 * spread * i / steps
            trace(ctx, x, y, w, h, spread / 2)
            ctx.stroke()
        }
        ctx.restore()

        if (hairline) {
            ctx.lineWidth = 1
            ctx.strokeStyle = String(Qt.alpha(textColor, 0.14))
            trace(ctx, x + 0.5, y + 0.5, w - 1, h - 1, 0)
            ctx.stroke()
        }

        // The ends that fade are a mask over the whole ring, not a gradient on each of its strokes:
        // those are too faint to fade in smooth steps and came out as blocks.
        if (fadeLeft > 0 || fadeRight > 0) {
            const l = Math.min(0.5, fadeLeft / width), r = Math.max(0.5, 1 - fadeRight / width)
            const g = ctx.createLinearGradient(0, 0, width, 0)
            g.addColorStop(0, fadeLeft > 0 ? "#00000000" : "#ff000000")
            g.addColorStop(l, "#ff000000")
            g.addColorStop(r, "#ff000000")
            g.addColorStop(1, fadeRight > 0 ? "#00000000" : "#ff000000")
            ctx.globalCompositeOperation = "destination-in"
            ctx.fillStyle = g
            ctx.fillRect(0, 0, width, height)
        }
    }
}
