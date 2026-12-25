import QtQuick
import "../../services"

// Thin desktop border around one screen in the notch's colour, with rounded inner
// corners, so the notch reads as part of the screen's edge. Hosted directly inside
// `Bar.qml` at `z: -10` (rather than a separate WlrLayer.Top window) so Hyprland
// can never stack the border above the bar or notch.
Canvas {
    id: root

    property bool isOrigin: false
    property string screenName: ""
    // Live [x, width] spans along the bar edge from Bar.qml (`notchSpans`).
    property var barSpans: []
    // Side-edge heights covered by corner-attached left/right bar notches (0 for islands or hidden).
    property real leftCornerHeight: 0
    property real rightCornerHeight: 0

    visible: UserSettings.barStyle === "notch" && !Overview.open && !FocusMode.active

    readonly property real corner: Theme.r(12)
    readonly property real r: corner
    // Shared with Notch and PanelFrame so concave shoulders & outlines meet on the exact same pixel.
    readonly property real frameT: Theme.notchFrameT
    readonly property color fillCol: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    readonly property bool outlined: Theme.outlined
    readonly property real bw: Theme.outlineWidth
    readonly property color col: Theme.outlineColor
    readonly property bool atBottom: UserSettings.atBottom
    readonly property int cutsRev: PillState.cutsRevision

    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onRChanged: requestPaint()
    onFrameTChanged: requestPaint()
    onFillColChanged: requestPaint()
    onOutlinedChanged: requestPaint()
    onBwChanged: requestPaint()
    onColChanged: requestPaint()
    onAtBottomChanged: requestPaint()
    onBarSpansChanged: requestPaint()
    onScreenNameChanged: requestPaint()
    onLeftCornerHeightChanged: requestPaint()
    onRightCornerHeightChanged: requestPaint()
    onCutsRevChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        const w = width, h = height
        ctx.reset()
        ctx.clearRect(0, 0, w, h)
        if (w <= 0 || h <= 0 || frameT <= 0)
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

        // 1. Fill full screen with the notch surface, paint the optional outline along the inner
        // edge (`frameT - bw .. frameT` to match Notch/PanelFrame's clipped stroke), then punch
        // out the desktop interior in one pass.
        ctx.fillStyle = String(fillCol)
        ctx.fillRect(0, 0, w, h)

        if (outlined && bw > 0) {
            ctx.beginPath()
            traceInner(frameT, frameT, w - 2 * frameT, h - 2 * frameT, r)
            ctx.lineWidth = 2 * bw
            ctx.strokeStyle = String(col)
            ctx.stroke()
        }

        ctx.save()
        ctx.globalCompositeOperation = "destination-out"
        ctx.beginPath()
        traceInner(frameT, frameT, w - 2 * frameT, h - 2 * frameT, r)
        ctx.fillStyle = "#000000"
        ctx.fill()
        ctx.restore()

        // 2. Gather live bar-edge spans (including shoulders), corner side spans, and flush panel cuts.
        const edgeSpans = { top: [], bottom: [], left: [], right: [] }
        const barEdge = atBottom ? "bottom" : "top"
        const spans = Array.isArray(barSpans) ? barSpans : []
        for (const [cx, cw] of spans)
            if (cw > 0) edgeSpans[barEdge].push([cx, cw])

        if (leftCornerHeight > 0)
            edgeSpans.left.push([atBottom ? h - leftCornerHeight : 0, leftCornerHeight])
        if (rightCornerHeight > 0)
            edgeSpans.right.push([atBottom ? h - rightCornerHeight : 0, rightCornerHeight])

        const pc = PillState.panelCuts
        for (const k in pc) {
            const c = pc[k]
            if (!c || !edgeSpans[c.edge] || c.length <= 0)
                continue
            const match = c.screenName ? (c.screenName === screenName) : isOrigin
            if (match)
                edgeSpans[c.edge].push([c.start, c.length])
        }

        const spanBounds = (start, len, limit) => {
            // Pull inward by 1 px on non-edge ends so Notch/PanelFrame's anti-aliased / FBO
            // shoulder tips never leave a 1 px slit against ScreenBorder.
            const a = start <= 0 ? 0 : Math.max(0, Math.round(start) + 1)
            const end = start + len
            const b = end >= limit ? limit : Math.min(limit, Math.round(end) - 1)
            return [a, Math.max(0, b - a)]
        }

        // Open each attached notch/panel span:
        // - When opaque, re-fill with `fillCol` instead of clearing to transparent so an
        //   anti-aliased or MultiEffect FBO edge can never reveal a 1 px wallpaper slit.
        // - When translucent, clear to transparent (inset 1 px) to avoid double-blending.
        const ft = Math.ceil(frameT)
        const opaque = fillCol.a >= 0.999
        const openRect = (rx, ry, rw, rh) => {
            if (rw <= 0 || rh <= 0)
                return
            if (opaque) {
                if (outlined) {
                    ctx.fillStyle = String(fillCol)
                    ctx.fillRect(rx, ry, rw, rh)
                }
            } else {
                ctx.clearRect(rx, ry, rw, rh)
            }
        }
        for (const [cx, cw] of edgeSpans.top)    { const [a, l] = spanBounds(cx, cw, w); openRect(a, 0, l, ft) }
        for (const [cx, cw] of edgeSpans.bottom) { const [a, l] = spanBounds(cx, cw, w); openRect(a, h - ft, l, ft) }
        for (const [cy, ch] of edgeSpans.left)   { const [a, l] = spanBounds(cy, ch, h); openRect(0, a, ft, l) }
        for (const [cy, ch] of edgeSpans.right)  { const [a, l] = spanBounds(cy, ch, h); openRect(w - ft, a, ft, l) }
        if (r > 0) {
            const cornerSize = Math.ceil(frameT + r)
            const cornerY = atBottom ? h - cornerSize : 0
            if (leftCornerHeight >= cornerSize)
                ctx.clearRect(0, cornerY, cornerSize, cornerSize)
            if (rightCornerHeight >= cornerSize)
                ctx.clearRect(w - cornerSize, cornerY, cornerSize, cornerSize)
        }
    }
}
