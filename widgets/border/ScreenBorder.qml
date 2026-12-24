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
    // Side-edge heights covered by corner-attached left/right bar notches (0 for islands or hidden).
    property real leftCornerHeight: 0
    property real rightCornerHeight: 0

    visible: UserSettings.barStyle === "notch" && !Overview.open && !FocusMode.active

    readonly property int thickness: 2
    // the inner corners' radius (squared by a skin with radiusScale 0, e.g. 16-bit)
    readonly property real corner: Theme.r(12)
    readonly property real t: thickness
    readonly property real r: corner
    readonly property real inset: r > 0 ? t : 0
    // On square outlined skins (16-bit), match the dark backing strip to the outline width
    // so no stray black strip peeks inside a thin border and thicker borders stay evenly backed.
    readonly property real frameT: (outlined && r === 0) ? bw : t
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
    onFrameTChanged: requestPaint()
    onFillColChanged: requestPaint()
    onOutlinedChanged: requestPaint()
    onBwChanged: requestPaint()
    onColChanged: requestPaint()
    onAtBottomChanged: requestPaint()
    onBarSpansChanged: requestPaint()
    onLeftCornerHeightChanged: requestPaint()
    onRightCornerHeightChanged: requestPaint()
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

        // 1. Filled screen frame (with rounded inner corners when r > 0)
        if (frameT > 0) {
            ctx.fillStyle = String(fillCol)
            ctx.fillRect(0, 0, w, h)
            ctx.save()
            ctx.globalCompositeOperation = "destination-out"
            ctx.beginPath()
            traceInner(frameT, frameT, w - 2 * frameT, h - 2 * frameT, r)
            ctx.fillStyle = "#000000"
            ctx.fill()
            ctx.restore()
        }

        // Gather live bar-edge spans, corner notch side spans, and flush edge-panel cuts
        const edgeSpans = { top: [], bottom: [], left: [], right: [] }
        const barEdge = atBottom ? "bottom" : "top"
        const spans = Array.isArray(barSpans) ? barSpans : []
        for (const [cx, cw] of spans)
            if (cw > 0) edgeSpans[barEdge].push([cx, cw])

        if (leftCornerHeight > 0)
            edgeSpans.left.push([atBottom ? h - leftCornerHeight : 0, leftCornerHeight])
        if (rightCornerHeight > 0)
            edgeSpans.right.push([atBottom ? h - rightCornerHeight : 0, rightCornerHeight])

        if (isOrigin) {
            const pc = PillState.panelCuts
            for (const k in pc) {
                const c = pc[k]
                if (c && edgeSpans[c.edge] && c.length > 0)
                    edgeSpans[c.edge].push([c.start, c.length])
            }
        }

        const spanBounds = (start, len) => {
            const a = Math.round(start)
            const b = Math.round(start + len)
            return [a, Math.max(0, b - a)]
        }

        // Clear the filled frame across notch/panel spans so translucent notches never double-blend
        const ft = Math.ceil(frameT)
        if (ft > 0) {
            for (const [cx, cw] of edgeSpans.top)    { const [a, l] = spanBounds(cx, cw); if (l > 0) ctx.clearRect(a, 0, l, ft) }
            for (const [cx, cw] of edgeSpans.bottom) { const [a, l] = spanBounds(cx, cw); if (l > 0) ctx.clearRect(a, h - ft, l, ft) }
            for (const [cy, ch] of edgeSpans.left)   { const [a, l] = spanBounds(cy, ch); if (l > 0) ctx.clearRect(0, a, ft, l) }
            for (const [cy, ch] of edgeSpans.right)  { const [a, l] = spanBounds(cy, ch); if (l > 0) ctx.clearRect(w - ft, a, ft, l) }
        }
        if (r > 0) {
            const cornerSize = Math.ceil(frameT + r)
            const cornerY = atBottom ? h - cornerSize : 0
            if (leftCornerHeight >= cornerSize)
                ctx.clearRect(0, cornerY, cornerSize, cornerSize)
            if (rightCornerHeight >= cornerSize)
                ctx.clearRect(w - cornerSize, cornerY, cornerSize, cornerSize)
        }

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

        // Open the outline cleanly across every attached notch or flush panel span;
        // Notch and PanelFrame paint their own perpendicular borders all the way to the screen edge.
        const obw = Math.ceil(bw)
        for (const [cx, cw] of edgeSpans.top)    { const [a, l] = spanBounds(cx, cw); if (l > 0) ctx.clearRect(a, inset, l, obw) }
        for (const [cx, cw] of edgeSpans.bottom) { const [a, l] = spanBounds(cx, cw); if (l > 0) ctx.clearRect(a, h - inset - obw, l, obw) }
        for (const [cy, ch] of edgeSpans.left)   { const [a, l] = spanBounds(cy, ch); if (l > 0) ctx.clearRect(inset, a, obw, l) }
        for (const [cy, ch] of edgeSpans.right)  { const [a, l] = spanBounds(cy, ch); if (l > 0) ctx.clearRect(w - inset - obw, a, obw, l) }
        if (r > 0) {
            const cornerSize = Math.ceil(inset + r + obw)
            const cornerY = atBottom ? h - cornerSize : 0
            if (leftCornerHeight >= cornerSize)
                ctx.clearRect(0, cornerY, cornerSize, cornerSize)
            if (rightCornerHeight >= cornerSize)
                ctx.clearRect(w - cornerSize, cornerY, cornerSize, cornerSize)
        }
    }
}
