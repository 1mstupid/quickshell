import QtQuick
import "../../services"

// Thin desktop border around one screen in the notch's colour, with rounded inner
// corners, so the notch reads as part of the screen's edge. Hosted directly inside
// `Bar.qml` at `z: -10` (rather than a separate WlrLayer.Top window) so Hyprland
// can never stack the border above the bar or notch.
Canvas {
    id: root

    property bool isOrigin: false
    // Live [x, width] spans along the bar edge from Bar.qml (`notchSpans`).
    property var barSpans: []

    visible: UserSettings.barStyle === "notch" && !Overview.open

    readonly property int thickness: 2
    // the inner corners' radius (squared by a skin with radiusScale 0, e.g. 16-bit)
    readonly property real corner: Theme.r(12)
    readonly property real t: thickness
    readonly property real r: corner
    readonly property real inset: r > 0 ? t : 0
    readonly property color fillCol: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    readonly property bool outlined: Theme.outlined
    readonly property real bw: Theme.outlineWidth
    readonly property color col: Theme.outlineColor
    readonly property bool atBottom: UserSettings.atBottom
    readonly property int cutsRev: PillState.cutsRevision

    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onTChanged: requestPaint()
    onRChanged: requestPaint()
    onFillColChanged: requestPaint()
    onOutlinedChanged: requestPaint()
    onBwChanged: requestPaint()
    onColChanged: requestPaint()
    onAtBottomChanged: requestPaint()
    onBarSpansChanged: requestPaint()
    onCutsRevChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        const w = width, h = height
        ctx.reset()
        ctx.clearRect(0, 0, w, h)
        if (w <= 0 || h <= 0)
            return

        const traceInner = (ix, iy, iw, ih, ir) => {
            if (ir > 0) {
                const rr = Math.min(ir, iw / 2, ih / 2)
                ctx.moveTo(ix + rr, iy)
                ctx.lineTo(ix + iw - rr, iy)
                ctx.quadraticCurveTo(ix + iw, iy, ix + iw, iy + rr)
                ctx.lineTo(ix + iw, iy + ih - rr)
                ctx.quadraticCurveTo(ix + iw, iy + ih, ix + iw - rr, iy + ih)
                ctx.lineTo(ix + rr, iy + ih)
                ctx.quadraticCurveTo(ix, iy + ih, ix, iy + ih - rr)
                ctx.lineTo(ix, iy + rr)
                ctx.quadraticCurveTo(ix, iy, ix + rr, iy)
            } else {
                ctx.rect(ix, iy, iw, ih)
            }
            ctx.closePath()
        }

        // 1. Filled screen frame with rounded inner corners (fill + destination-out cutout)
        ctx.fillStyle = String(fillCol)
        ctx.fillRect(0, 0, w, h)
        ctx.save()
        ctx.globalCompositeOperation = "destination-out"
        ctx.beginPath()
        traceInner(t, t, w - 2 * t, h - 2 * t, r)
        ctx.fillStyle = "#000000"
        ctx.fill()
        ctx.restore()

        // Gather live bar-edge spans + any flush edge-panel cuts on the origin screen
        const edgeSpans = { top: [], bottom: [], left: [], right: [] }
        const barEdge = atBottom ? "bottom" : "top"
        const spans = Array.isArray(barSpans) ? barSpans : []
        for (const [cx, cw] of spans)
            if (cw > 0) edgeSpans[barEdge].push([cx, cw])

        if (isOrigin) {
            const pc = PillState.panelCuts
            for (const k in pc) {
                const c = pc[k]
                if (c && edgeSpans[c.edge] && c.length > 0)
                    edgeSpans[c.edge].push([c.start, c.length])
            }
        }

        // Clear the 2px filled frame across notch/panel spans so translucent notches never double-blend
        for (const [cx, cw] of edgeSpans.top)    ctx.clearRect(Math.round(cx), 0, Math.round(cw), t)
        for (const [cx, cw] of edgeSpans.bottom) ctx.clearRect(Math.round(cx), h - t, Math.round(cw), t)
        for (const [cy, ch] of edgeSpans.left)   ctx.clearRect(0, Math.round(cy), t, Math.round(ch))
        for (const [cy, ch] of edgeSpans.right)  ctx.clearRect(w - t, Math.round(cy), t, Math.round(ch))

        // 2. Optional crisp border outline (16-bit skin or Border setting)
        if (!outlined)
            return

        const x = inset
        const y = inset
        const rw = w - 2 * inset
        const rh = h - 2 * inset

        ctx.save()
        ctx.beginPath()
        traceInner(x, y, rw, rh, r)
        ctx.clip()
        ctx.lineWidth = 2 * bw
        ctx.strokeStyle = String(col)
        ctx.beginPath()
        traceInner(x, y, rw, rh, r)
        ctx.stroke()
        ctx.restore()

        // Open the outline along every edge where a notch island or flush panel attaches
        for (const [cx, cw] of edgeSpans.top) {
            const x0 = Math.round(cx)
            const gw = Math.round(cw) - 2 * bw
            if (gw > 0) ctx.clearRect(x0 + bw, inset, gw, bw)
        }
        for (const [cx, cw] of edgeSpans.bottom) {
            const x0 = Math.round(cx)
            const gw = Math.round(cw) - 2 * bw
            if (gw > 0) ctx.clearRect(x0 + bw, h - inset - bw, gw, bw)
        }
        for (const [cy, ch] of edgeSpans.left) {
            const y0 = Math.round(cy)
            const gh = Math.round(ch) - 2 * bw
            if (gh > 0) ctx.clearRect(inset, y0 + bw, bw, gh)
        }
        for (const [cy, ch] of edgeSpans.right) {
            const y0 = Math.round(cy)
            const gh = Math.round(ch) - 2 * bw
            if (gh > 0) ctx.clearRect(w - inset - bw, y0 + bw, bw, gh)
        }
    }
}
