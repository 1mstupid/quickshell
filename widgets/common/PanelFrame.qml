import QtQuick
import QtQuick.Effects
import "../../services"

// Shared surface, placement, and entrance/exit animation for standalone overlay panels.
// Supports five positions ("top", "bottom", "left", "right", "center"):
//   - In `bar` and `pill` bar styles (or when centered): renders as a floating rounded card
//     inset cleanly from screen edges and the bar, animating with a directional slide or scale.
//   - In `notch` bar style (on an edge): attaches flush to that screen edge with concave
//     notch shoulders and expands directly out of the edge.
Item {
    id: frame

    // Panel placement: "top" | "bottom" | "left" | "right" | "center"
    property string position: "center"
    // Target body size once fully open.
    property real contentW: 320
    property real contentH: 200
    // Open progress: 0 = closed, 1 = open (elastic overshoot is clamped safely where needed).
    property real progress: 0
    // Content lives inside `body`, sized to `contentW` x `contentH`.
    default property alias content: body.data

    readonly property Item bodyItem: body
    // Flush edge-attached notch mode applies only in notch bar style for edge positions.
    readonly property bool flush: UserSettings.barStyle === "notch" && position !== "center"
    readonly property bool isHorizontalEdge: position === "top" || position === "bottom"
    readonly property bool isVerticalEdge: position === "left" || position === "right"
    // Unified obsidian/paper base matching the bar across both flush and floating panels.
    readonly property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)

    // Clamped [0, 1] progress for opacity and scale; raw positive progress for elastic expansion.
    readonly property real p: Math.max(0, Math.min(1, progress))
    readonly property real pGrow: Math.max(0, progress)

    // Floating margins: keeps clear of the screen edge and of the bar on its edge.
    readonly property real edgeMargin: 12
    readonly property real barClear: Theme.effectiveBarHeight
        + (UserSettings.pill ? 8 : UserSettings.barGap) + 10
    readonly property real topClear: !UserSettings.atBottom ? barClear : edgeMargin
    readonly property real bottomClear: UserSettings.atBottom ? barClear : edgeMargin

    // Dynamic body dimensions: flush panels expand along their outward axis from the edge.
    readonly property real curW: flush && isVerticalEdge ? Math.max(1, contentW * pGrow) : contentW
    readonly property real curH: flush && isHorizontalEdge ? Math.max(1, contentH * pGrow) : contentH

    // Resting position of the body on screen (before floating slide offset).
    readonly property real baseX: {
        if (position === "left")
            return flush ? 0 : edgeMargin
        if (position === "right")
            return flush ? width - curW : width - curW - edgeMargin
        return Math.round((width - curW) / 2)
    }
    readonly property real baseY: {
        if (position === "top")
            return flush ? 0 : topClear
        if (position === "bottom")
            return flush ? height - curH : height - curH - bottomClear
        return Math.round((height - curH) / 2)
    }

    // Subtle directional slide for floating edge panels; flush panels expand out of the edge instead.
    readonly property real slideDist: 18
    readonly property real slideX: flush ? 0
        : position === "left" ? -slideDist * (1 - p)
        : position === "right" ? slideDist * (1 - p) : 0
    readonly property real slideY: flush ? 0
        : position === "top" ? -slideDist * (1 - p)
        : position === "bottom" ? slideDist * (1 - p) : 0

    readonly property real bodyX: baseX + slideX
    readonly property real bodyY: baseY + slideY

    anchors.fill: parent

    // ── Flush notch-shoulder surface (notch bar style on top/bottom/left/right) ──
    Canvas {
        id: flushSurface

        readonly property string pos: frame.position
        readonly property real shoulder: Theme.r(10)
        readonly property real corner: Theme.r(UserSettings.cornerRadius)
        readonly property color bg: frame.fillColor
        readonly property color accentCol: Theme.accent
        readonly property color fgCol: Theme.fg
        readonly property bool glowOn: Theme.glow
        readonly property bool outlined: Theme.outlined
        readonly property bool glassEdge: Theme.glass && !outlined
        readonly property bool softEdge: Theme.softSkin && !outlined && !glowOn && !glassEdge
        readonly property color outlineCol: Theme.outlineColor
        readonly property real outlineW: Theme.outlineWidth
        readonly property color hairlineCol: glassEdge
            ? Qt.alpha("#ffffff", Theme.light ? 0.65 : 0.24)
            : softEdge ? Theme.surfaceBorder : Qt.alpha(fgCol, 0.14)

        visible: frame.flush && frame.pGrow > 0.01
        // Extra margin on the two cross-axis sides to accommodate concave notch shoulders.
        readonly property real padX: frame.isHorizontalEdge ? shoulder : 0
        readonly property real padY: frame.isVerticalEdge ? shoulder : 0

        x: frame.bodyX - padX
        y: frame.bodyY - padY
        width: frame.curW + 2 * padX
        height: frame.curH + 2 * padY

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPosChanged: requestPaint()
        onBgChanged: requestPaint()
        onAccentColChanged: requestPaint()
        onFgColChanged: requestPaint()
        onGlowOnChanged: requestPaint()
        onOutlinedChanged: requestPaint()
        onGlassEdgeChanged: requestPaint()
        onSoftEdgeChanged: requestPaint()
        onOutlineColChanged: requestPaint()
        onOutlineWChanged: requestPaint()
        onHairlineColChanged: requestPaint()
        onCornerChanged: requestPaint()
        onShoulderChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        // Draws one canonical top-attached notch silhouette rotated/mirrored to whichever
        // screen edge the panel is flush with.
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (width <= 0 || height <= 0)
                return

            const pos = frame.position
            const s = shoulder
            // Canonical dimensions: `bw` runs along the attached edge, `bh` reaches inward.
            const bw = frame.isHorizontalEdge ? frame.curW : frame.curH
            const bh = frame.isHorizontalEdge ? frame.curH : frame.curW
            if (bw <= 0 || bh <= 0)
                return

            ctx.save()
            // Map canonical (0..bw along attached edge, 0..bh inward) into canvas coordinates.
            if (pos === "top") {
                ctx.translate(s, 0)
            } else if (pos === "bottom") {
                ctx.translate(s, height)
                ctx.scale(1, -1)
            } else if (pos === "left") {
                ctx.translate(0, s)
                ctx.rotate(Math.PI / 2)
                ctx.scale(1, -1)
            } else if (pos === "right") {
                ctx.translate(width, s)
                ctx.rotate(Math.PI / 2)
            }

            const r = Math.min(corner, bw / 2, bh / 2)
            const sh = Math.min(s, bh)

            const trace = () => {
                ctx.beginPath()
                ctx.moveTo(-sh, 0)
                ctx.lineTo(bw + sh, 0)
                // Right concave shoulder flaring from the attached screen edge.
                ctx.quadraticCurveTo(bw, 0, bw, sh)
                ctx.lineTo(bw, bh - r)
                ctx.quadraticCurveTo(bw, bh, bw - r, bh)
                ctx.lineTo(r, bh)
                ctx.quadraticCurveTo(0, bh, 0, bh - r)
                ctx.lineTo(0, sh)
                // Left concave shoulder flaring back to the screen edge.
                ctx.quadraticCurveTo(0, 0, -sh, 0)
                ctx.closePath()
            }

            trace()
            ctx.fillStyle = String(bg)
            ctx.fill()

            // Default skin: subtle accent glow along the inward edge.
            if (glowOn) {
                const gh = Math.min(bh / 2, 16)
                ctx.save()
                trace()
                ctx.clip()
                const g = ctx.createLinearGradient(0, bh, 0, bh - gh)
                g.addColorStop(0, String(Qt.alpha(accentCol, 0.25)))
                g.addColorStop(1, "#00000000")
                ctx.fillStyle = g
                ctx.fillRect(-sh, bh - gh, bw + 2 * sh, gh)
                ctx.restore()
            }

            // Hairline edge (Liquid glass, Soft skin, or Default glow hairline), omitting the flush screen edge.
            if (glowOn || softEdge || glassEdge) {
                ctx.save()
                ctx.beginPath()
                ctx.rect(-sh - 1, 1, bw + 2 * sh + 2, bh + 1)
                ctx.clip()
                trace()
                ctx.lineWidth = 1
                ctx.strokeStyle = String(hairlineCol)
                ctx.stroke()
                ctx.restore()
            }

            // Outlined skin (16-bit / Border setting): inner border omitting the flush screen edge.
            if (outlined) {
                ctx.save()
                trace()
                ctx.clip()
                ctx.beginPath()
                ctx.rect(-sh - 1, outlineW, bw + 2 * sh + 2, bh + 1)
                ctx.clip()
                trace()
                ctx.lineWidth = 2 * outlineW
                ctx.strokeStyle = String(outlineCol)
                ctx.stroke()
                ctx.restore()
            }

            ctx.restore()
        }
    }

    // ── Floating card surface (bar/pill styles or centered position) ──
    Rectangle {
        id: floatingSurface
        visible: !frame.flush && frame.p > 0.001
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        radius: Theme.r(UserSettings.cornerRadius)
        color: frame.fillColor
        opacity: frame.p
        scale: frame.position === "center" ? 0.95 + 0.05 * frame.p : 1

        // Routes border/glow/Soft-rim through GlowRing so every skin styles floating panels consistently.
        GlowRing {
            topLeft: floatingSurface.radius
            topRight: floatingSurface.radius
            bottomLeft: floatingSurface.radius
            bottomRight: floatingSurface.radius
            strength: 0.24
            spread: 7
        }
    }

    // ── Panel content host ──
    Item {
        id: body
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        clip: frame.flush ? frame.p < 0.99 : false
        opacity: frame.flush ? Math.max(0, (frame.p - 0.25) / 0.75) : frame.p
        scale: !frame.flush && frame.position === "center" ? 0.95 + 0.05 * frame.p : 1

        // Absorbs clicks inside the panel so the parent window's click-outside catcher never fires.
        MouseArea {
            anchors.fill: parent
            z: -1
        }
    }
}
